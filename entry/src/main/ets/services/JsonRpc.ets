/**
 * JSON-RPC 2.0 client speaking Concord's framed IPC protocol.
 *
 * Transport: HarmonyOS LocalSocket (unix domain socket, @ohos.net.socket
 * LocalSocket) with a TCPSocket fallback (used when a desktop-side core
 * listens on 127.0.0.1).
 *
 * Wire format (concord crates/ipc/src/auth.rs + frame.rs):
 *   1. Client -> core: u32 LE length (16) + 16-byte nonce  [initiator]
 *   2. Core -> client: u32 LE length (48) + 16-byte nonce + 32-byte HMAC
 *      HMAC = HMAC-SHA256(key = token_ascii, "concord-ipc/1" || 0x02 || our_nonce || their_nonce)
 *   3. Client -> core: u32 LE length (32) + HMAC
 *      HMAC = HMAC-SHA256(key = token_ascii, "concord-ipc/1" || 0x01 || our_nonce || their_nonce)
 *   4. Frames: u32 LE length + JSON (requests: {jsonrpc:"2.0", id, method, params};
 *      responses: {jsonrpc:"2.0", id, result|error}; notifications: {jsonrpc:"2.0", method, params}).
 */
import { socket } from '@kit.NetworkKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { RpcError } from './Models';

/** Typed JSON object used as JSON-RPC params. */
export type RpcParams = Record<string, Object>;

class PendingCall {
  resolve: (value: Object | null) => void;
  reject: (err: Error) => void;

  constructor(resolve: (value: Object | null) => void, reject: (err: Error) => void) {
    this.resolve = resolve;
    this.reject = reject;
  }
}

export type NotificationListener = (method: string, params: Object | null) => void;

const HANDSHAKE_LABEL: string = 'concord-ipc/1';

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

function u32le(value: number): Uint8Array {
  const out = new Uint8Array(4);
  out[0] = value & 0xff;
  out[1] = (value >>> 8) & 0xff;
  out[2] = (value >>> 16) & 0xff;
  out[3] = (value >>> 24) & 0xff;
  return out;
}

function readU32le(buf: Uint8Array, offset: number): number {
  return (buf[offset] | (buf[offset + 1] << 8) | (buf[offset + 2] << 16) | (buf[offset + 3] << 24)) >>> 0;
}

export function frameBytes(body: Uint8Array): Uint8Array {
  return concatBytes([u32le(body.length), body]);
}

function utf8Encode(text: string): Uint8Array {
  const encoder = new util.TextEncoder();
  return encoder.encodeInto(text);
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
  private listener: NotificationListener | null = null;
  private disconnectListener: (() => void) | null = null;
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

  /** Dials a core listening on a unix socket (LocalSocket). */
  async connectUnix(path: string, token: string): Promise<void> {
    this.endpointLabel = path;
    const sock = socket.constructLocalSocketInstance();
    this.local = sock;
    sock.on('message', (info: socket.LocalSocketMessageInfo) => {
      this.onChunk(new Uint8Array(info.message));
    });
    sock.on('error', (err: BusinessError) => {
      this.failAll(new Error('local socket error: ' + err.code + ' ' + err.message));
    });
    sock.on('close', () => {
      this.failAll(new Error('local socket closed'));
    });
    await sock.connect({ address: { address: path }, timeout: 5000 });
    await this.handshake(token);
  }

  /** Dials a core listening on TCP (e.g. desktop concord daemon) - fallback path. */
  async connectTcp(host: string, port: number, token: string): Promise<void> {
    this.endpointLabel = host + ':' + port.toString();
    const sock = socket.constructTCPSocketInstance();
    this.tcp = sock;
    sock.on('message', (info: socket.SocketMessageInfo) => {
      this.onChunk(new Uint8Array(info.message));
    });
    sock.on('error', (err: BusinessError) => {
      this.failAll(new Error('tcp socket error: ' + err.code + ' ' + err.message));
    });
    sock.on('close', () => {
      this.failAll(new Error('tcp socket closed'));
    });
    await sock.connect({ address: { address: host, port: port, family: 1 }, timeout: 5000 });
    await this.handshake(token);
  }

  private async handshake(token: string): Promise<void> {
    this.token = token;
    this.isOpen = true;
    this.handshakeDone = false;
    const nonce = randomBytes(16);
    this.ourNonce = nonce;
    const ok = new Promise<boolean>((resolve: (v: boolean) => void, reject: (e: Error) => void) => {
      this.handshakeWaiter = new PendingCall((v: Object | null) => resolve(v === true), reject);
      const timer = setTimeout(() => {
        if (this.handshakeWaiter !== null) {
          this.handshakeWaiter.reject(new Error('concord handshake timed out'));
          this.handshakeWaiter = null;
        }
      }, 5000);
      // Keep the timer from leaking past a fast handshake.
      this.handshakeTimer = timer;
    });
    await this.rawSend(frameBytes(nonce));
    const passed = await ok;
    if (this.handshakeTimer !== -1) {
      clearTimeout(this.handshakeTimer);
      this.handshakeTimer = -1;
    }
    if (!passed) {
      throw new Error('concord handshake refused');
    }
  }

  private handshakeTimer: number = -1;

  private async onHandshakeFrame(payload: Uint8Array): Promise<void> {
    const waiter = this.handshakeWaiter;
    this.handshakeWaiter = null;
    try {
      if (payload.length !== 48 || this.ourNonce === null) {
        throw new Error('malformed handshake reply');
      }
      const theirNonce = payload.slice(0, 16);
      const claimed = payload.slice(16, 48);
      const label = utf8Encode(HANDSHAKE_LABEL);
      const responderMac = await hmacSha256(this.token,
        concatBytes([label, new Uint8Array([2]), this.ourNonce, theirNonce]));
      if (!constantTimeEquals(responderMac, claimed)) {
        throw new Error('concord handshake proof rejected');
      }
      const initiatorMac = await hmacSha256(this.token,
        concatBytes([label, new Uint8Array([1]), this.ourNonce, theirNonce]));
      await this.rawSend(frameBytes(initiatorMac));
      this.handshakeDone = true;
      if (waiter !== null) {
        waiter.resolve(true);
      }
    } catch (err) {
      const error = err instanceof Error ? err : new Error('handshake failed');
      if (waiter !== null) {
        waiter.reject(error);
      }
      this.failAll(error);
    }
  }

  private async rawSend(data: Uint8Array): Promise<void> {
    const buf = data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength);
    if (this.local !== null) {
      await this.local.send({ data: buf });
    } else if (this.tcp !== null) {
      await this.tcp.send({ data: buf });
    } else {
      throw new Error('socket is not open');
    }
  }

  private onChunk(chunk: Uint8Array): void {
    this.rx = concatBytes([this.rx, chunk]);
    this.pump = this.pump.then(() => this.drainFrames()).catch(() => {
      // Errors are surfaced through failAll inside drainFrames.
    });
  }

  private async drainFrames(): Promise<void> {
    while (this.rx.length >= 4) {
      const length = readU32le(this.rx, 0);
      if (this.rx.length < 4 + length) {
        return;
      }
      const payload = this.rx.slice(4, 4 + length);
      this.rx = this.rx.slice(4 + length);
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
      text = util.TextDecoder.create('utf-8').decodeToString(payload);
    } catch (err) {
      return;
    }
    let msg: Record<string, Object>;
    try {
      msg = JSON.parse(text) as Record<string, Object>;
    } catch (err) {
      return;
    }
    if (msg === null || typeof msg !== 'object') {
      return;
    }
    const idObj = msg['id'];
    if (idObj !== undefined && idObj !== null) {
      const id = Number(idObj);
      const pending = this.pending.get(id);
      if (pending !== undefined) {
        this.pending.delete(id);
        const errObj = msg['error'] as Record<string, Object> | undefined;
        if (errObj !== undefined && errObj !== null) {
          const codeObj = errObj['code'];
          const code = codeObj !== undefined ? String(codeObj) : 'error';
          const messageObj = errObj['message'];
          const message = messageObj !== undefined ? String(messageObj) : 'RPC error';
          pending.reject(new RpcError(code, message) as Error);
        } else {
          const result = msg['result'];
          pending.resolve(result !== undefined ? result : null);
        }
        return;
      }
    }
    const method = msg['method'];
    if (typeof method === 'string' && this.listener !== null) {
      const params = msg['params'];
      (this.listener as NotificationListener)(method, params !== undefined ? params : null);
    }
  }

  private failAll(err: Error): void {
    this.isOpen = false;
    this.handshakeDone = false;
    if (this.handshakeWaiter !== null) {
      this.handshakeWaiter.reject(err);
      this.handshakeWaiter = null;
    }
    this.pending.forEach((call: PendingCall) => {
      call.reject(err);
    });
    this.pending.clear();
    if (this.disconnectListener !== null) {
      (this.disconnectListener as () => void)();
    }
  }

  /**
   * Sends a JSON-RPC 2.0 request and resolves with `result`.
   * Throws RpcError when the core answers with an error object.
   */
  call(method: string, params?: RpcParams | null, timeoutMs: number = 15000): Promise<Object | null> {
    if (!this.connected) {
      return Promise.reject(new Error('core not connected'));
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
      return Promise.reject(new Error('failed to encode request'));
    }
    return new Promise<Object | null>((resolve: (v: Object | null) => void, reject: (e: Error) => void) => {
      let settled = false;
      const timer = setTimeout(() => {
        if (!settled) {
          settled = true;
          this.pending.delete(id);
          reject(new Error('RPC timeout: ' + method));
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
        const pending = this.pending.get(id);
        if (pending !== undefined) {
          this.pending.delete(id);
          pending.reject(err);
        }
      });
    });
  }

  close(): void {
    this.isOpen = false;
    this.handshakeDone = false;
    try {
      if (this.local !== null) {
        this.local.close();
      }
      if (this.tcp !== null) {
        this.tcp.close();
      }
    } catch (err) {
      // already closed
    }
    this.local = null;
    this.tcp = null;
    this.failAll(new Error('client closed'));
  }
}
