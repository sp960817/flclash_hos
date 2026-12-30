/**
 * JSON-RPC 2.0 client speaking Concord's framed IPC protocol (WS0).
 *
 * Transport: HarmonyOS LocalSocket (unix domain socket, @ohos.net.socket
 * LocalSocket) with a TCPSocket fallback (desktop-side core on 127.0.0.1).
 *
 * Wire format (concord crates/ipc/src/auth.rs + frame.rs):
 *   1. Client -> core: u32 LE length (16) + 16-byte nonce  [initiator]
 *   2. Core -> client: u32 LE length (48) + 16-byte nonce + 32-byte HMAC
 *      HMAC = HMAC-SHA256(key = token_ascii, "concord-ipc/1" || 0x02 || our_nonce || their_nonce)
 *   3. Client -> core: u32 LE length (32) + HMAC
 *      HMAC = HMAC-SHA256(key = token_ascii, "concord-ipc/1" || 0x01 || our_nonce || their_nonce)
 *   4. Frames: u32 LE length + UTF-8 JSON.
 *      request:       {jsonrpc:"2.0", id:<number>, method, params?}
 *      response:      {jsonrpc:"2.0", id, result} | {jsonrpc:"2.0", id, error:{code,message,data:{kind,...}}}
 *      notification:  {jsonrpc:"2.0", method, params}   (client->core: $/credit, $/cancel;
 *                                                         core->client: $/event)
 *
 * This layer only moves JSON: stream bookkeeping ($/event params, $/credit,
 * $/cancel, resubscribe) lives in ConcordCore.ets, errors are turned into
 * RpcError by parseRpcError() from models/CoreModels.ets (reads error.data.kind).
 */
import { socket } from '@kit.NetworkKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { RpcError, parseRpcError } from './models/CoreModels';

/** Typed JSON object used as JSON-RPC params. */
export type RpcParams = Record<string, Object>;

/** Largest frame accepted from the core (concord MAX_MESSAGE is 64 MiB). */
const MAX_FRAME_BYTES: number = 64 * 1024 * 1024;

class PendingCall {
  resolve: (value: Object | null) => void;
  reject: (err: Error) => void;

  constructor(resolve: (value: Object | null) => void, reject: (err: Error) => void) {
    this.resolve = resolve;
    this.reject = reject;
  }
}

export type NotificationListener = (method: string, params: Object | null) => void;

/** Result of starting a request: its wire id (known before the answer) + the promise. */
export interface RpcCallHandle {
  id: number;
  promise: Promise<Object | null>;
}

const HANDSHAKE_LABEL: string = 'concord-ipc/1';
const LOCAL_CONNECT_TIMEOUT_MS: number = 6000;
const TCP_CONNECT_TIMEOUT_MS: number = 6000;
const HANDSHAKE_STEP_TIMEOUT_MS: number = 5000;

function concatBytes(parts: Uint8Array[]): Uint8Array {
  let total = 0;
  for (const p of parts) {
    total += p.length;
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (const p of parts) {
    out.set(p, offset);
    offset += p.length;
  }
  return out;
}

export function bytesToHex(bytes: Uint8Array): string {
  let out = '';
  for (let i = 0; i < bytes.length; i++) {
    const h = bytes[i].toString(16);
    out += h.length === 1 ? '0' + h : h;
  }
  return out;
}

export function hexToBytes(hex: string): Uint8Array {
  const len = Math.floor(hex.length / 2);
  const out = new Uint8Array(len);
  for (let i = 0; i < len; i++) {
    out[i] = parseInt(hex.substring(i * 2, i * 2 + 2), 16);
  }
  return out;
}

function readU32le(buf: Uint8Array, offset: number): number {
  return (buf[offset] | (buf[offset + 1] << 8) | (buf[offset + 2] << 16) | (buf[offset + 3] << 24)) >>> 0;
}

export function frameBytes(body: Uint8Array): Uint8Array {
  const out = new Uint8Array(body.length + 4);
  out[0] = body.length & 0xff;
  out[1] = (body.length >>> 8) & 0xff;
  out[2] = (body.length >>> 16) & 0xff;
  out[3] = (body.length >>> 24) & 0xff;
  out.set(body, 4);
  return out;
}

// Text codecs are stateless and thread-bound to the JS thread; create once.
let sharedEncoder: util.TextEncoder | null = null;
let sharedDecoder: util.TextDecoder | null = null;

function utf8Encode(text: string): Uint8Array {
  if (sharedEncoder === null) {
    sharedEncoder = new util.TextEncoder();
  }
  return sharedEncoder.encodeInto(text);
}

function utf8Decode(payload: Uint8Array): string {
  if (sharedDecoder === null) {
    sharedDecoder = util.TextDecoder.create('utf-8');
  }
  return sharedDecoder.decodeToString(payload);
}

export async function hmacSha256(keyAscii: string, data: Uint8Array): Promise<Uint8Array> {
  const generator = cryptoFramework.createSymKeyGenerator('HMAC');
  const blob: cryptoFramework.DataBlob = { data: utf8Encode(keyAscii) };
  const symKey = await generator.convertKey(blob);
  const mac = cryptoFramework.createMac('SHA256');
  await mac.init(symKey);
  const input: cryptoFramework.DataBlob = { data: data };
  await mac.update(input);
  const output = await mac.doFinal();
  return output.data;
}

function randomBytes(len: number): Uint8Array {
  const rand = cryptoFramework.createRandom();
  const out = rand.generateRandomSync(len);
  return out.data;
}

function constantTimeEquals(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) {
    return false;
  }
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff === 0;
}

export class JsonRpcClient {
  private local: socket.LocalSocket | null = null;
  private tcp: socket.TCPSocket | null = null;
  private rx: Uint8Array = new Uint8Array(0);
  private pump: Promise<void> = Promise.resolve();
  private pending: Map<number, PendingCall> = new Map<number, PendingCall>();
  private nextId: number = 1;
  private token: string = '';
  private ourNonce: Uint8Array | null = null;
  private handshakeDone: boolean = false;
  private handshakeWaiter: PendingCall | null = null;
  private handshakeTimer: number = -1;
  private listener: NotificationListener | null = null;
  private disconnectListener: (() => void) | null = null;
  private rpcTimeoutListener: ((method: string, pendingCount: number) => void) | null = null;
  private closeWaiters: Set<() => void> = new Set<() => void>();
  private isOpen: boolean = false;
  private endpointLabel: string = '';

  get connected(): boolean {
    return this.isOpen && this.handshakeDone;
  }

  get endpoint(): string {
    return this.endpointLabel;
  }

  setNotificationListener(listener: NotificationListener | null): void {
    this.listener = listener;
  }

  setDisconnectListener(listener: (() => void) | null): void {
    this.disconnectListener = listener;
  }

  /** Invoked after an RPC request times out and its pending entry was removed. */
  setRpcTimeoutListener(listener: ((method: string, pendingCount: number) => void) | null): void {
    this.rpcTimeoutListener = listener;
  }

  get pendingCount(): number {
    return this.pending.size;
  }

  /**
   * Bounds a native Promise that has no reliable JS-level settle guarantee
   * (LocalSocket.connect, LocalSocket.send, crypto HMAC). Rejects immediately
   * when failAll()/close() runs (closeWaiters), so a hanging native call never
   * keeps an await suspended even if timer callbacks are deferred by doze.
   */
  private async guardAsync<T>(work: Promise<T>, timeoutMs: number, timeoutMessage: string): Promise<T> {
    let timer: number = -1;
    let rejectGate: (e: Error) => void = (_e: Error): void => {};
    const gate = new Promise<T>((_resolve: (v: T) => void, reject: (e: Error) => void) => {
      rejectGate = reject;
    });
    const abortFn = (): void => {
      rejectGate(new Error('client closed'));
    };
    this.closeWaiters.add(abortFn);
    const timeout = new Promise<T>((_resolve: (v: T) => void, reject: (e: Error) => void) => {
      timer = setTimeout(() => {
        reject(new Error(timeoutMessage));
        this.failAll(new Error(timeoutMessage));
      }, timeoutMs);
    });
    try {
      return await Promise.race([work, gate, timeout]);
    } finally {
      if (timer !== -1) {
        clearTimeout(timer);
        timer = -1;
      }
      this.closeWaiters.delete(abortFn);
    }
  }

  private static closeLocalInstance(sock: socket.LocalSocket): void {
    try {
      sock.close().catch(() => {});
    } catch (err) {
      // already closed
    }
  }

  private static closeTcpInstance(sock: socket.TCPSocket): void {
    try {
      sock.close().catch(() => {});
    } catch (err) {
      // already closed
    }
  }

  /** Dials a core listening on a unix socket (LocalSocket). */
  async connectUnix(path: string, token: string): Promise<void> {
    this.endpointLabel = path;
    if (this.local !== null || this.tcp !== null) {
      this.close();
    }
    const sock = socket.constructLocalSocketInstance();
    this.local = sock;
    try {
      sock.on('message', (info: socket.LocalSocketMessageInfo) => {
        if (this.local !== sock) {
          return;
        }
        this.onChunk(new Uint8Array(info.message));
      });
      sock.on('error', (err: BusinessError) => {
        if (this.local !== sock) {
          return;
        }
        this.failAll(new Error('local socket error: ' + err.code + ' ' + err.message));
      });
      sock.on('close', () => {
        if (this.local !== sock) {
          return;
        }
        this.failAll(new Error('local socket closed'));
      });
      const connectWork = sock.connect({ address: { address: path }, timeout: 5000 }).then(() => {
        if (this.local !== sock) {
          // Native connect completed after close()/timeout: close the fd again.
          JsonRpcClient.closeLocalInstance(sock);
        }
      });
      await this.guardAsync(connectWork, LOCAL_CONNECT_TIMEOUT_MS, 'local socket connect timed out');
      if (this.local !== sock) {
        throw new Error('socket closed during connect');
      }
      await this.handshake(token);
    } catch (err) {
      const error = err instanceof Error ? err : new Error('local socket connect failed');
      // A detached socket was already closed. Only a late successful connect
      // can acquire another descriptor, handled by connectWork above.
      if (this.local === sock) {
        this.failAll(error);
      }
      throw error;
    }
  }

  /** Dials a core listening on TCP (desktop concord daemon) - fallback path. */
  async connectTcp(host: string, port: number, token: string): Promise<void> {
    this.endpointLabel = host + ':' + port.toString();
    if (this.local !== null || this.tcp !== null) {
      this.close();
    }
    const sock = socket.constructTCPSocketInstance();
    this.tcp = sock;
    try {
      sock.on('message', (info: socket.SocketMessageInfo) => {
        if (this.tcp !== sock) {
          return;
        }
        this.onChunk(new Uint8Array(info.message));
      });
      sock.on('error', (err: BusinessError) => {
        if (this.tcp !== sock) {
          return;
        }
        this.failAll(new Error('tcp socket error: ' + err.code + ' ' + err.message));
      });
      sock.on('close', () => {
        if (this.tcp !== sock) {
          return;
        }
        this.failAll(new Error('tcp socket closed'));
      });
      const connectWork = sock.connect({ address: { address: host, port: port, family: 1 }, timeout: 5000 }).then(() => {
        if (this.tcp !== sock) {
          JsonRpcClient.closeTcpInstance(sock);
        }
      });
      await this.guardAsync(connectWork, TCP_CONNECT_TIMEOUT_MS, 'tcp socket connect timed out');
      if (this.tcp !== sock) {
        throw new Error('socket closed during connect');
      }
      await this.handshake(token);
    } catch (err) {
      const error = err instanceof Error ? err : new Error('tcp socket connect failed');
      if (this.tcp === sock) {
        this.failAll(error);
      }
      throw error;
    }
  }

  private async handshake(token: string): Promise<void> {
    this.token = token;
    this.isOpen = true;
    this.handshakeDone = false;
    const nonce = randomBytes(16);
    this.ourNonce = nonce;
    const ok = new Promise<boolean>((resolve: (v: boolean) => void, reject: (e: Error) => void) => {
      this.handshakeWaiter = new PendingCall((v: Object | null) => resolve(v === true), reject);
      this.handshakeTimer = setTimeout(() => {
        if (this.handshakeWaiter !== null) {
          this.failAll(new Error('concord handshake timed out'));
        }
      }, 5000);
    });
    this.guardAsync(this.rawSend(frameBytes(nonce)), HANDSHAKE_STEP_TIMEOUT_MS, 'handshake send timed out')
      .catch((err: Error) => {
        if (this.ourNonce === nonce) {
          this.failAll(err);
        }
      });
    const passed = await ok;
    if (this.handshakeTimer !== -1) {
      clearTimeout(this.handshakeTimer);
      this.handshakeTimer = -1;
    }
    if (!passed) {
      throw new Error('concord handshake refused');
    }
  }

  private async onHandshakeFrame(payload: Uint8Array): Promise<void> {
    const waiter = this.handshakeWaiter;
    if (waiter === null) {
      this.failAll(new Error('unexpected handshake frame'));
      return;
    }
    try {
      if (payload.length !== 48 || this.ourNonce === null) {
        throw new Error('malformed handshake reply');
      }
      const theirNonce = payload.slice(0, 16);
      const claimed = payload.slice(16, 48);
      const label = utf8Encode(HANDSHAKE_LABEL);
      const responderMac = await this.guardAsync(hmacSha256(this.token,
        concatBytes([label, new Uint8Array([2]), this.ourNonce, theirNonce])),
        HANDSHAKE_STEP_TIMEOUT_MS, 'handshake verify timed out');
      if (this.handshakeWaiter !== waiter) {
        return;
      }
      if (!constantTimeEquals(responderMac, claimed)) {
        throw new Error('concord handshake proof rejected');
      }
      const initiatorMac = await this.guardAsync(hmacSha256(this.token,
        concatBytes([label, new Uint8Array([1]), this.ourNonce, theirNonce])),
        HANDSHAKE_STEP_TIMEOUT_MS, 'handshake proof timed out');
      if (this.handshakeWaiter !== waiter) {
        return;
      }
      await this.guardAsync(this.rawSend(frameBytes(initiatorMac)), HANDSHAKE_STEP_TIMEOUT_MS,
        'handshake reply timed out');
      if (this.handshakeWaiter === waiter) {
        this.handshakeWaiter = null;
        this.handshakeDone = true;
        waiter.resolve(true);
      }
    } catch (err) {
      if (this.handshakeWaiter === waiter) {
        this.failAll(err instanceof Error ? err : new Error('handshake failed'));
      }
    }
  }

  private async rawSend(data: Uint8Array): Promise<void> {
    // frameBytes() already returns a fresh full-buffer view; only subarray
    // views need a copy to get an exact ArrayBuffer.
    const buf: ArrayBuffer = data.byteOffset === 0 && data.byteLength === data.buffer.byteLength
      ? data.buffer as ArrayBuffer
      : data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength);
    if (this.local !== null) {
      await this.local.send({ data: buf });
    } else if (this.tcp !== null) {
      await this.tcp.send({ data: buf });
    } else {
      throw new Error('socket is not open');
    }
  }

  private onChunk(chunk: Uint8Array): void {
    this.rx = this.rx.length === 0 ? chunk : concatBytes([this.rx, chunk]);
    this.pump = this.pump.then(() => this.drainFrames()).catch(() => {
      // Errors are surfaced through failAll inside drainFrames.
    });
  }

  private async drainFrames(): Promise<void> {
    while (this.rx.length >= 4) {
      const length = readU32le(this.rx, 0);
      if (length > MAX_FRAME_BYTES) {
        this.failAll(new Error('frame too large: ' + length.toString()));
        return;
      }
      if (this.rx.length < 4 + length) {
        return;
      }
      const payload = this.rx.slice(4, 4 + length);
      // A socket read may contain many log frames. Advance a view instead
      // of copying the entire remaining batch after each record.
      this.rx = this.rx.length === 4 + length ? new Uint8Array(0) : this.rx.subarray(4 + length);
      if (!this.handshakeDone) {
        await this.onHandshakeFrame(payload);
      } else {
        this.onRpcFrame(payload);
      }
    }
  }

  private onRpcFrame(payload: Uint8Array): void {
    let text = '';
    try {
      text = utf8Decode(payload);
    } catch (err) {
      return;
    }
    let parsed: Object | null = null;
    try {
      parsed = JSON.parse(text) as Object;
    } catch (err) {
      return;
    }
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return;
    }
    const msg = parsed as Record<string, Object>;
    const idObj = msg['id'];
    const hasId = idObj !== undefined && idObj !== null;
    if (hasId) {
      const id = Number(idObj);
      const pending = this.pending.get(id);
      if (pending !== undefined) {
        this.pending.delete(id);
        const errObj = msg['error'];
        if (errObj !== undefined && errObj !== null) {
          pending.reject(parseRpcError(errObj) as Error);
        } else {
          const result = msg['result'];
          pending.resolve(result !== undefined ? result : null);
        }
        return;
      }
      // A response for an id we no longer wait for (timed out / cancelled) is dropped.
      return;
    }
    // id:null error replies (payload_too_large, still_in_flight) have no caller to settle.
    const method = msg['method'];
    if (typeof method === 'string' && this.listener !== null) {
      const params = msg['params'];
      (this.listener as NotificationListener)(method as string, params !== undefined ? params : null);
    }
  }

  /**
   * Fails everything in flight and marks the client closed. The disconnect
   * listener fires once per open connection.
   */
  private failAll(err: Error): void {
    const wasOpen = this.isOpen;
    this.rx = new Uint8Array(0);
    this.ourNonce = null;
    this.token = '';
    this.closeSockets();
    this.isOpen = false;
    this.handshakeDone = false;
    if (this.handshakeTimer !== -1) {
      clearTimeout(this.handshakeTimer);
      this.handshakeTimer = -1;
    }
    if (this.closeWaiters.size > 0) {
      const waiters: Array<() => void> = [];
      this.closeWaiters.forEach((abort: () => void) => waiters.push(abort));
      this.closeWaiters.clear();
      for (const abort of waiters) {
        try {
          abort();
        } catch (e) {
          // ignore abort callback failure
        }
      }
    }
    if (this.handshakeWaiter !== null) {
      const waiter = this.handshakeWaiter;
      this.handshakeWaiter = null;
      waiter.reject(err);
    }
    const calls: PendingCall[] = [];
    this.pending.forEach((call: PendingCall) => {
      calls.push(call);
    });
    this.pending.clear();
    for (const call of calls) {
      call.reject(err);
    }
    if (wasOpen && this.disconnectListener !== null) {
      (this.disconnectListener as () => void)();
    }
  }

  /**
   * Sends a JSON-RPC 2.0 request and returns its wire id + result promise.
   * Returns null when the session is not connected (nothing was sent).
   */
  callWithId(method: string, params?: RpcParams | null, timeoutMs: number = 15000): RpcCallHandle | null {
    if (!this.connected) {
      return null;
    }
    const id = this.nextId++;
    const req: Record<string, Object> = {
      'jsonrpc': '2.0',
      'id': id,
      'method': method
    };
    if (params !== undefined && params !== null) {
      req['params'] = params;
    }
    let body = '';
    try {
      body = JSON.stringify(req);
    } catch (err) {
      const failed = Promise.reject<Object | null>(new Error('failed to encode request'));
      // Avoid an unhandled rejection when the caller never attaches a handler.
      failed.catch(() => {
      });
      return { id: id, promise: failed };
    }
    const promise = new Promise<Object | null>((resolve: (v: Object | null) => void,
      reject: (e: Error) => void) => {
      let settled = false;
      const timer = setTimeout(() => {
        if (!settled) {
          settled = true;
          this.pending.delete(id);
          const cancel: RpcParams = { 'id': id };
          this.notify('$/cancel', cancel);
          reject(new Error('RPC timeout: ' + method));
          const listener = this.rpcTimeoutListener;
          if (listener !== null) {
            try {
              listener(method, this.pending.size);
            } catch (cbErr) {
              // Timeout observer must never break request settlement.
            }
          }
        }
      }, timeoutMs);
      this.pending.set(id, new PendingCall((v: Object | null) => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          resolve(v);
        }
      }, (e: Error) => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          reject(e);
        }
      }));
      this.rawSend(frameBytes(utf8Encode(body))).catch((err: Error) => {
        this.failAll(err instanceof Error ? err : new Error('send failed'));
      });
    });
    return { id: id, promise: promise };
  }

  /**
   * Sends a JSON-RPC 2.0 request and resolves with `result`.
   * Rejects with RpcError (kind = error.data.kind) when the core answers with an error.
   */
  call(method: string, params?: RpcParams | null, timeoutMs: number = 15000): Promise<Object | null> {
    const handle = this.callWithId(method, params, timeoutMs);
    if (handle === null) {
      return Promise.reject(new Error('core not connected'));
    }
    return handle.promise;
  }

  /**
   * Sends a one-way notification (`$/credit`, `$/cancel`, ...). Returns false
   * when the session is not connected.
   */
  notify(method: string, params?: RpcParams | null): boolean {
    if (!this.connected) {
      return false;
    }
    const message: Record<string, Object> = {
      'jsonrpc': '2.0',
      'method': method
    };
    if (params !== undefined && params !== null) {
      message['params'] = params;
    }
    let body = '';
    try {
      body = JSON.stringify(message);
    } catch (err) {
      return false;
    }
    this.rawSend(frameBytes(utf8Encode(body))).catch((err: Error) => {
      // A broken stream socket fails the whole transport so pending RPCs release now.
      this.failAll(err instanceof Error ? err : new Error('notify send failed'));
    });
    return true;
  }

  /** Closes the socket; pending calls reject, the disconnect listener fires once. */
  close(): void {
    const err = new Error('client closed');
    this.failAll(err);
  }

  private closeSockets(): void {
    const local = this.local;
    const tcp = this.tcp;
    this.local = null;
    this.tcp = null;
    try {
      if (local !== null) {
        local.close().catch(() => {});
      }
    } catch (err2) {
      // already closed
    }
    try {
      if (tcp !== null) {
        tcp.close().catch(() => {});
      }
    } catch (err3) {
      // already closed
    }
  }
}
