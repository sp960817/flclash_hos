/**
 * High-level client for the Concord core (concord-net/concord @ 75f4014).
 *
 * Two ways to reach the *one* core:
 *  - In-process: the NAPI bridge (`libconcord.so`) starts the core in the
 *    current process (`concord_start`) and opens a JSON-RPC session listener
 *    (`concord_listen`) on `filesDir/concord.sock`; this class dials it.
 *    The VPN extension process does this with `startLocal(filesDir, true)`
 *    and publishes `filesDir/concord-session.json`; the UI process does it
 *    without publishing when the VPN is off.
 *  - External: `connectExternal(socket, token, filesDir)` dials the listener
 *    owned by the VPN extension process (single-core hand-over, WS0).
 *
 * Stream protocol (concord crates/rpc/src/{session,pump,envelope}.rs):
 *  - a `*.watch` call returns `{sub, snapshot?}`; the watch is opened with
 *    `credit: 0` and the client then sends `$/credit {sub, n: 4}`;
 *  - events arrive as the notification `$/event` with
 *    `{sub, seq, data: [...], dropped?: n}`; each consumed batch is credited
 *    back once 2 batches are owed (FlClash core_watch.dart);
 *  - `{sub, seq, resync: true}` ends the stream: the client drops held state
 *    and re-opens the same watch (fresh snapshot);
 *  - `$/cancel {id}` with the watch call's request id ends a subscription.
 *
 * Every later workstream extends the app through `request(method, params)`
 * (typed passthrough) and the `onXxx(...)` sinks registered here — there is
 * no need to edit this file again.
 */
import native from 'libconcordbridge.so';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { JsonRpcClient, RpcCallHandle, RpcParams, bytesToHex } from './JsonRpc';
import { RecipeHooks } from './Recipe';
import { CoreSession } from './CoreSession';
import {
  ConnectionDelta,
  ConnectionInfo,
  CoreEvent,
  CoreState,
  CoreStats,
  CreditLedger,
  DnsEntry,
  DelayResult,
  DelayRunEvent,
  EngineStatus,
  GeneralState,
  LogEntry,
  MeshStatus,
  ProxyDelta,
  ProxyGroups,
  ProxyState,
  RouteStamp,
  RpcError,
  RuleEntry,
  Traffic,
  WATCH_INITIAL_CREDIT,
  WATCH_RESYNC_DELAY_MS,
  WarningInfo,
  WatchOpen,
  WatchEventBatch,
  applyProxyDelta,
  asRecord,
  emptyConnectionDelta,
  emptyProxyGroups,
  parseConnectionDelta,
  parseConnectionSnapshot,
  parseCoreEvent,
  parseCoreStats,
  parseDelayResult,
  parseDelayRunEvent,
  parseDnsEntry,
  parseEngineStatus,
  parseGeneralState,
  parseLogEntry,
  parseMeshStatus,
  parseProxyDelta,
  parseProxyGroups,
  parseProxyStates,
  parseRouteStamp,
  parseRuleList,
  parseTraffic,
  parseWatchEvent,
  parseWatchOpen,
  parseWarnings,
  toRuleItems
} from './models/CoreModels';
import { ProxyGroup, ProxyNode, RuleItem } from './Models';

/** Fluent builder for JSON-RPC params (ArkTS forbids untyped object literals). */
export class Params {
  private map: RpcParams = {};

  set(key: string, value: Object): Params {
    this.map[key] = value;
    return this;
  }

  build(): RpcParams {
    return this.map;
  }
}

export const PROTOCOL_MIN: number = 1;
export const PROTOCOL_MAX: number = 1;
export const CLIENT_NAME: string = 'FlClash-HarmonyOS';
export const CLIENT_VERSION: string = '0.9.7';
/** Android API level reported to core.init (mirrors the old port's constant). */
export const CLIENT_SDK_INT: number = 26;

export type CoreStateListener = (state: CoreState, detail: string) => void;
export type EngineStatusSink = (status: EngineStatus) => void;
export type TrafficSink = (traffic: Traffic) => void;
export type ProxiesStateSink = (state: ProxyGroups) => void;
export type ConnectionsSink = (snapshot: ConnectionInfo[] | null, delta: ConnectionDelta | null) => void;
export type LogSink = (entry: LogEntry) => void;
export type DnsSink = (entry: DnsEntry) => void;
export type RouteSink = (stamp: RouteStamp) => void;
export type MeshSink = (status: MeshStatus) => void;
export type EventsSink = (event: CoreEvent) => void;
export type DelayRunSink = (event: DelayRunEvent) => void;

/** Every stream the core session can hold (one active subscription per kind). */
export type StreamKind =
  'engineState' | 'traffic' | 'proxies' | 'connections' | 'connectionCounters' | 'logs' | 'dns' | 'route' | 'mesh' | 'events' | 'delayRun';

// RpcCoreApi.applyConfig inherits CoreClient's three-minute default.
const CONFIG_APPLY_TIMEOUT_MS: number = 180000;
const WATCH_OPEN_TIMEOUT_MS: number = 30000;
const LOG_DOMAIN: number = 0x0f1c;
const LOG_TAG: string = 'FlClash';

/** One active (or intended) stream subscription: sub id -> typed handler. */
class WatchDef {
  kind: StreamKind;
  method: string;
  params: RpcParams;
  active: boolean = true;
  resyncing: boolean = false;
  requestId: number = 0;
  sub: number = -1;
  ledger: CreditLedger = new CreditLedger();
  onSnapshot: (snapshot: Object | null) => void;
  onEvent: (event: Object) => void;

  constructor(kind: StreamKind, method: string, params: RpcParams,
    onSnapshot: (snapshot: Object | null) => void, onEvent: (event: Object) => void) {
    this.kind = kind;
    this.method = method;
    this.params = params;
    this.onSnapshot = onSnapshot;
    this.onEvent = onEvent;
  }
}

export class ConcordCore {
  private static instance: ConcordCore | null = null;

  static get(): ConcordCore {
    if (ConcordCore.instance === null) {
      ConcordCore.instance = new ConcordCore();
    }
    return ConcordCore.instance;
  }

  private rpc: JsonRpcClient = new JsonRpcClient();
  private sessionReady: boolean = false;
  private state: CoreState = 'disconnected';
  private detail: string = '';
  private stateListeners: CoreStateListener[] = [];
  private engineStatusSinks: EngineStatusSink[] = [];
  private logSinks: LogSink[] = [];
  private trafficSinks: TrafficSink[] = [];
  private proxyStateSinks: ProxiesStateSink[] = [];
  private connectionSinks: ConnectionsSink[] = [];
  private dnsSinks: DnsSink[] = [];
  private routeSinks: RouteSink[] = [];
  private meshSinks: MeshSink[] = [];
  private eventsSinks: EventsSink[] = [];
  private delayRunSinks: DelayRunSink[] = [];

  private proxyState: ProxyGroups = emptyProxyGroups();
  private engineStatus: EngineStatus | null = null;

  private watchDefs: Map<StreamKind, WatchDef> = new Map<StreamKind, WatchDef>();
  private bySub: Map<number, WatchDef> = new Map<number, WatchDef>();

  private socketPath: string = '';
  private token: string = '';
  private filesDir: string = '';
  private usingNative: boolean = false;
  private publishedSession: boolean = false;
  private externalActive: boolean = false;
  private localRetired: boolean = false;

  // ---- state -------------------------------------------------------------

  /** Runtime diagnostics (visible as `[FlClash] ...` in hilog, tag FlClash). */
  private log(msg: string): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, '[FlClash] %{public}s', msg);
  }

  getState(): CoreState {
    return this.state;
  }

  getDetail(): string {
    return this.detail;
  }

  nativeVersion(): string {
    try {
      return native.bridgeVersion();
    } catch (err) {
      return 'native bridge unavailable';
    }
  }

  hasNativeCore(): boolean {
    try {
      return native.bridgeVersion().indexOf('stub') !== 0;
    } catch (err) {
      return false;
    }
  }

  onState(listener: CoreStateListener): void {
    this.stateListeners.push(listener);
  }

  private setState(state: CoreState, detail: string): void {
    this.state = state;
    this.detail = detail;
    for (const listener of this.stateListeners) {
      listener(state, detail);
    }
  }

  /** Clears the cached engine status (no live session can observe it any more). */
  private resetEngineStatus(): void {
    this.engineStatus = null;
  }

  onEngineStatus(sink: EngineStatusSink): void {
    this.engineStatusSinks.push(sink);
  }

  onLog(sink: LogSink): void {
    this.logSinks.push(sink);
  }

  onTraffic(sink: TrafficSink): void {
    this.trafficSinks.push(sink);
  }

  private addSink<T>(sinks: T[], sink: T): () => void {
    sinks.push(sink);
    let subscribed = true;
    return () => {
      if (subscribed) {
        subscribed = false;
        const index = sinks.indexOf(sink);
        if (index >= 0) {
          sinks.splice(index, 1);
        }
      }
    };
  }

  onProxies(sink: ProxiesStateSink): () => void {
    return this.addSink(this.proxyStateSinks, sink);
  }

  onConnections(sink: ConnectionsSink): () => void {
    return this.addSink(this.connectionSinks, sink);
  }

  onDns(sink: DnsSink): () => void {
    return this.addSink(this.dnsSinks, sink);
  }

  onRoute(sink: RouteSink): void {
    this.routeSinks.push(sink);
  }

  onMesh(sink: MeshSink): () => void {
    return this.addSink(this.meshSinks, sink);
  }

  /** A local eventsResynced marker signals that consumers must reload derived state. */
  onEvents(sink: EventsSink): void {
    this.eventsSinks.push(sink);
  }

  onDelayRun(sink: DelayRunSink): void {
    this.delayRunSinks.push(sink);
  }

  /** Current reduced proxy.watch state (snapshot + deltas applied). */
  getProxyState(): ProxyGroups {
    return this.proxyState;
  }

  getEngineStatus(): EngineStatus | null {
    return this.engineStatus;
  }

  isConnected(): boolean {
    return this.rpc.connected && this.state === 'connected';
  }

  /** True while this process owns an in-process core listener (VPN off in the UI process, or the extension). */
  isLocalActive(): boolean {
    return this.usingNative;
  }

  /** True when the local listener was stopped; a core listens once per process (concord listen.rs). */
  isLocalRetired(): boolean {
    return this.localRetired;
  }

  /** True while the session targets the VPN extension's core (dialling or connected). */
  isExternalActive(): boolean {
    return this.externalActive;
  }

  isExternalConnected(): boolean {
    return this.externalActive && this.isConnected();
  }

  // ---- session lifecycle (single core hand-over) -------------------------

  /**
   * Starts the core in this process (NAPI) and dials its RPC listener.
   * `publishSession` (VPN extension only) writes filesDir/concord-session.json
   * after hello/init so the UI cannot race the owner to initialize the engine.
   * A concord core listens once per process: after `stop()` /
   * `releaseLocalForExtension()` this returns false with a detail saying so.
   */
  async startLocal(filesDir: string, publishSession: boolean = false): Promise<boolean> {
    if (this.state === 'connected') {
      return true;
    }
    if (this.state === 'connecting') {
      return false;
    }
    if (this.localRetired) {
      this.setState('disconnected', 'local core listener was handed over or stopped; a concord core listens once per process');
      return false;
    }
    this.setState('connecting', 'starting core');
    this.log('startLocal: concord_start (publishSession=' + (publishSession ? '1' : '0') + ')');
    if (!this.hasNativeCore()) {
      let why = 'libconcord.so is not bundled (stub bridge)';
      try {
        why = native.lastError();
      } catch (err) {
        why = 'native bridge unavailable';
      }
      this.setState('error', why);
      return false;
    }
    this.filesDir = filesDir;
    this.socketPath = CoreSession.socketPath(filesDir);
    this.token = this.makeToken();
    const startRet = native.startCore();
    this.log('startLocal: concord_start -> ' + startRet.toString());
    if (startRet !== 0) {
      this.setState('error', 'concord_start failed: ' + native.lastError());
      return false;
    }
    const listenRet = native.listenStart(this.socketPath, this.token);
    this.log('startLocal: concord_listen(' + this.socketPath + ') -> ' + listenRet.toString());
    if (listenRet !== 0) {
      if (listenRet === -7) {
        // "the core has listened and stopped already: a core listens once"
        this.localRetired = true;
      }
      this.setState('error', 'concord_listen failed (' + listenRet.toString() + '): ' + native.lastError());
      return false;
    }
    this.usingNative = true;
    this.externalActive = false;
    this.publishedSession = false;
    const rpc = this.replaceClient();
    const ok = await this.dial(rpc, this.socketPath, this.token, filesDir);
    this.log('startLocal: dial ok=' + (ok ? 'true' : 'false'));
    if (!ok || rpc !== this.rpc || !rpc.connected) {
      return false;
    }
    if (publishSession) {
      this.publishedSession = CoreSession.write(filesDir, this.socketPath, this.token);
      this.log('startLocal: session file written=' + (this.publishedSession ? 'true' : 'false'));
      if (!this.publishedSession) {
        this.setState('error', 'session publication failed');
        return false;
      }
    }
    return true;
  }

  /** Validate and stamp one snapshot before any follow-up engine RPC. */
  markTunnelRunning(): boolean {
    return this.usingNative && this.publishedSession &&
      CoreSession.markRunning(this.filesDir, CoreSession.diagnosticId, this.token);
  }

  /** Refuse a late teardown or redial against a replacement publication. */
  ownsPublication(): boolean {
    if (!this.publishedSession || !this.usingNative) {
      return false;
    }
    const current = CoreSession.read(this.filesDir);
    return current !== null && current.socket === this.socketPath && current.token === this.token;
  }

  /** Recover only the extension's control client. Never start/listen/apply again. */
  async reconnectOwner(): Promise<boolean> {
    if (this.state === 'connecting' || this.isConnected() || !this.ownsPublication()) {
      return false;
    }
    this.setState('connecting', 'reconnecting owner');
    return this.dial(this.replaceClient(), this.socketPath, this.token, this.filesDir);
  }

  /** Dials an externally owned listener (the VPN extension's core). */
  async connectExternal(path: string, token: string, filesDir: string): Promise<boolean> {
    if (this.state === 'connected' && this.externalActive && this.socketPath === path && this.token === token) {
      return true;
    }
    if (this.state === 'connecting') {
      return false;
    }
    this.filesDir = filesDir;
    this.socketPath = path;
    this.token = token;
    this.usingNative = false;
    this.publishedSession = false;
    this.externalActive = true;
    this.log('connectExternal: dialling extension core at ' + path);
    this.setState('connecting', 'dialing ' + path);
    const rpc = this.replaceClient();
    const ok = await this.dial(rpc, path, token, filesDir);
    this.log('connectExternal: dial ok=' + (ok ? 'true' : 'false'));
    return ok;
  }

  /** TCP fallback for a core listening on localhost (desktop daemon). */
  async connectTcp(host: string, port: number, token: string, filesDir: string): Promise<boolean> {
    this.filesDir = filesDir;
    this.usingNative = false;
    this.externalActive = false;
    this.setState('connecting', 'dialing tcp ' + host + ':' + port.toString());
    const rpc = this.replaceClient();
    try {
      await rpc.connectTcp(host, port, token);
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'tcp connect failed';
      this.failDial(rpc, msg);
      return false;
    }
    return await this.afterHandshake(rpc, filesDir);
  }

  /**
   * Single-core hand-over: retires this process's local core listener right
   * before the VPN extension starts its own core (VpnManager.start calls it).
   * The watch definitions are kept so they are re-opened on the extension's
   * core as soon as `connectExternal` succeeds.
   */
  releaseLocalForExtension(): void {
    const hadListener = this.usingNative || this.publishedSession;
    this.usingNative = false;
    this.publishedSession = false;
    if (hadListener) {
      this.localRetired = true;
      try {
        native.listenStop();
      } catch (err) {
        // listener already gone
      }
    }
    this.replaceClient();
    this.log('releaseLocalForExtension: local listener retired (hadListener=' + (hadListener ? '1' : '0') + ')');
    this.setState('disconnected', 'local core retired for the VPN extension');
  }

  /** Drops the external session (VPN stopped or a failed external dial). Keeps watch definitions. */
  closeExternal(): void {
    this.externalActive = false;
    this.usingNative = false;
    this.publishedSession = false;
    this.replaceClient();
    this.log('closeExternal: external session dropped');
    this.setState('disconnected', 'VPN extension core closed');
  }

  private makeToken(): string {
    // 16 CSPRNG bytes -> 32 lowercase hex digits (`concord_listen` requires exactly that).
    try {
      const bytes = cryptoFramework.createRandom().generateRandomSync(16).data;
      return bytesToHex(bytes);
    } catch (err) {
      let out = '';
      for (let i = 0; i < 32; i++) {
        out += Math.floor(Math.random() * 16).toString(16);
      }
      return out;
    }
  }

  private replaceClient(): JsonRpcClient {
    // Drop the previous client silently (its listeners must not fire into this session).
    const previous = this.rpc;
    previous.setNotificationListener(null);
    previous.setDisconnectListener(null);
    previous.close();
    this.detachSubs();
    this.resetEngineStatus();
    const client = new JsonRpcClient();
    this.rpc = client;
    this.attachRpcListeners(client);
    return client;
  }

  private failDial(client: JsonRpcClient, message: string): void {
    if (client !== this.rpc) {
      return;
    }
    client.setDisconnectListener(null);
    client.close();
    this.externalActive = false;
    this.setState('error', message);
  }

  private async dial(client: JsonRpcClient, path: string, token: string, filesDir: string): Promise<boolean> {
    try {
      await client.connectUnix(path, token);
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'ipc connect failed';
      this.log('dial: ipc connect failed: ' + msg);
      this.failDial(client, 'ipc connect failed: ' + msg);
      return false;
    }
    return await this.afterHandshake(client, filesDir);
  }

  private attachRpcListeners(client: JsonRpcClient): void {
    client.setNotificationListener((method: string, params: Object | null) => {
      if (client === this.rpc && client.connected) {
        this.onNotification(method, params);
      }
    });
    client.setDisconnectListener(() => {
      if (client === this.rpc) {
        this.onDisconnect();
      }
    });
  }

  private onDisconnect(): void {
    this.detachSubs();
    this.resetEngineStatus();
    this.log('rpc disconnected (state=' + this.state + ' externalActive=' + (this.externalActive ? '1' : '0') + ')');
    if (this.state === 'connected' || this.state === 'connecting') {
      this.setState('disconnected', this.externalActive ? 'VPN extension core connection closed' : 'core session closed');
    }
  }

  private async afterHandshake(rpc: JsonRpcClient, filesDir: string): Promise<boolean> {
    if (rpc !== this.rpc || !rpc.connected) {
      return false;
    }
    // HelloResult already carries the engine status. Never infer "created" from a failed read.
    let method = 'core.hello';
    try {
      const range = new Params().set('min', PROTOCOL_MIN).set('max', PROTOCOL_MAX).build();
      const client = new Params().set('name', CLIENT_NAME).set('version', CLIENT_VERSION).build();
      const hello = asRecord(await rpc.call(method, new Params().set('protocol', range).set('client', client).build()));
      if (rpc !== this.rpc || !rpc.connected) {
        return false;
      }
      if (hello === null || hello['protocol'] !== PROTOCOL_MAX) {
        throw new Error('invalid protocol');
      }
      const engine = asRecord(hello['engine']);
      if (engine === null || typeof engine['state'] !== 'string' || engine['state'] === '') {
        throw new Error('missing engine state');
      }
      if (engine['state'] === 'created') {
        method = 'core.init';
        await rpc.call(method, new Params().set('home', filesDir).set('sdkInt', CLIENT_SDK_INT).build());
      }
    } catch (err) {
      this.failDial(rpc, method + ' failed: ' + (err instanceof Error ? err.message : 'RPC error'));
      return false;
    }
    if (rpc !== this.rpc || !rpc.connected) {
      return false;
    }
    this.sessionReady = true;
    await this.resubscribeAll(rpc);
    if (rpc !== this.rpc || !rpc.connected) {
      return false;
    }
    this.log('handshake done: ' + (this.usingNative ? 'in-process core' : 'external core'));
    this.setState('connected', this.usingNative ? 'in-process core' : 'external core');
    return true;
  }

  /**
   * Tears the session down. For the local core this also stops the listener
   * (and so retires the core for this process) and removes the hand-over file
   * if this session published it. Used by the VPN extension in onDestroy.
   */
  stop(): void {
    const hadNative = this.usingNative;
    const published = this.ownsPublication();
    const dir = this.filesDir;
    this.usingNative = false;
    this.publishedSession = false;
    this.externalActive = false;
    this.watchDefs.clear();
    this.replaceClient();
    if (hadNative) {
      this.localRetired = true;
      try {
        native.listenStop();
      } catch (err) {
        // listener already gone
      }
    }
    if (published && dir !== '') {
      CoreSession.clear(dir);
    }
    this.log('stop: listener stopped, session cleared (published=' + (published ? '1' : '0') + ')');
    this.setState('disconnected', 'stopped');
  }

  // ---- typed passthrough (extension point for every later workstream) ----

  /**
   * Public typed passthrough to any concord RPC method. Every later
   * workstream calls this (usually via its own services/XxxApi.ets) instead
   * of editing this file:
   *   ConcordCore.get().request('probe.outboundIp',
   *     new Params().set('proxy', name).set('urls', urls).build())
   * Rejects with RpcError (err.kind === error.data.kind).
   */
  request(method: string, params?: RpcParams | null, timeoutMs?: number): Promise<Object | null> {
    return this.rpc.call(method, params, timeoutMs);
  }

  /**
   * Opens a stream method just for its snapshot and cancels it at once
   * (`$/cancel {id}`), mirroring FlClash CoreClient.snapshot.
   */
  async snapshot(method: string, params?: RpcParams | null, timeoutMs: number = WATCH_OPEN_TIMEOUT_MS):
    Promise<Object | null> {
    const rpc = this.rpc;
    const handle = rpc.callWithId(method, params, timeoutMs);
    if (handle === null) {
      throw new Error('core not connected');
    }
    const result = await handle.promise;
    try {
      if (rpc !== this.rpc || !rpc.connected) {
        throw new Error('core session closed');
      }
      const opened: WatchOpen | null = parseWatchOpen(result);
      if (opened === null || !opened.hasSnapshot) {
        return null;
      }
      return opened.snapshot;
    } finally {
      rpc.notify('$/cancel', new Params().set('id', handle.id).build());
    }
  }

  // ---- stream layer -------------------------------------------------------

  /**
   * (Re)subscribe a stream. One subscription per kind: an existing one is
   * cancelled and replaced. Params are sent with `credit: 0`; the initial
   * credit goes out once the core answers with the sub id.
   */
  private async subscribe(kind: StreamKind, method: string, baseParams: RpcParams | null,
    onSnapshot: (snapshot: Object | null) => void, onEvent: (event: Object) => void): Promise<boolean> {
    const params: RpcParams = {};
    if (baseParams !== null) {
      const keys = Object.keys(baseParams);
      for (const k of keys) {
        params[k] = baseParams[k];
      }
    }
    params['credit'] = 0;
    const existing = this.watchDefs.get(kind);
    if (existing !== undefined && existing.active && (existing.sub >= 0 || existing.resyncing ||
      ((kind === 'connections' || kind === 'connectionCounters') && existing.requestId > 0)) && this.rpc.connected &&
      kind !== 'delayRun' && JSON.stringify(existing.params) === JSON.stringify(params)) {
      return existing.sub >= 0;
    }
    if (existing !== undefined) {
      this.cancelDef(existing);
    }
    const def = new WatchDef(kind, method, params, onSnapshot, onEvent);
    this.watchDefs.set(kind, def);
    if (!this.sessionReady || !this.rpc.connected) {
      if (kind === 'delayRun') {
        this.unwatch(kind);
      }
      // Not connected yet: afterHandshake -> resubscribeAll opens it on connect.
      return false;
    }
    const opened = await this.openWatch(def);
    if (!opened && kind === 'delayRun' && this.watchDefs.get(kind) === def) {
      this.watchDefs.delete(kind);
    }
    return opened;
  }

  private async openWatch(def: WatchDef): Promise<boolean> {
    if (!def.active || !this.rpc.connected) {
      return false;
    }
    const rpc = this.rpc;
    const resynced = def.resyncing;
    const handle: RpcCallHandle | null = rpc.callWithId(def.method, def.params, WATCH_OPEN_TIMEOUT_MS);
    if (handle === null) {
      return false;
    }
    def.requestId = handle.id;
    let result: Object | null = null;
    try {
      result = await handle.promise;
    } catch (err) {
      if (rpc === this.rpc && def.requestId === handle.id) {
        def.requestId = 0;
      }
      return false;
    }
    if (rpc !== this.rpc || !rpc.connected || !def.active || def.requestId !== handle.id) {
      return false;
    }
    const opened: WatchOpen | null = parseWatchOpen(result);
    if (opened === null) {
      def.requestId = 0;
      rpc.notify('$/cancel', new Params().set('id', handle.id).build());
      return false;
    }
    def.resyncing = false;
    def.sub = opened.sub;
    def.ledger.reset();
    this.bySub.set(opened.sub, def);
    // The watch was opened with credit: 0; grant the initial credit now (FlClash _initialCredit = 4).
    this.rpc.notify('$/credit', new Params().set('sub', opened.sub).set('n', WATCH_INITIAL_CREDIT).build());
    if (resynced && def.kind === 'events') {
      def.onEvent(new Params().set('type', 'eventsResynced').build());
    }
    if (opened.hasSnapshot) {
      def.onSnapshot(opened.snapshot);
    }
    return true;
  }

  private async resubscribeAll(rpc: JsonRpcClient): Promise<void> {
    if (this.watchDefs.size === 0) {
      return;
    }
    const defs: WatchDef[] = [];
    this.watchDefs.forEach((def: WatchDef) => {
      defs.push(def);
    });
    for (const def of defs) {
      if (rpc !== this.rpc || !rpc.connected) {
        return;
      }
      if (def.active && def.sub < 0) {
        try {
          await this.openWatch(def);
        } catch (err) {
          // a failed re-open stays in watchDefs for the next connection
        }
      }
    }
  }

  private cancelDef(def: WatchDef): void {
    def.active = false;
    def.resyncing = false;
    if (def.sub >= 0) {
      this.bySub.delete(def.sub);
      def.sub = -1;
    }
    if (def.requestId > 0 && this.rpc.connected) {
      this.rpc.notify('$/cancel', new Params().set('id', def.requestId).build());
    }
    def.requestId = 0;
    def.ledger.reset();
  }

  /** Ends the subscription of `kind` (no-op when there is none). */
  unwatch(kind: StreamKind): void {
    const def = this.watchDefs.get(kind);
    if (def === undefined) {
      return;
    }
    this.watchDefs.delete(kind);
    this.cancelDef(def);
  }

  private detachSubs(): void {
    this.sessionReady = false;
    this.bySub.clear();
    this.watchDefs.delete('delayRun');
    this.proxyState = emptyProxyGroups();
    this.watchDefs.forEach((def: WatchDef) => {
      def.sub = -1;
      def.requestId = 0;
      def.resyncing = false;
      def.ledger.reset();
    });
  }

  private onNotification(method: string, params: Object | null): void {
    if (method === '$/event') {
      this.onWatchEvent(params);
      return;
    }
    // concord has no other server notifications; requests/responses are handled by JsonRpc.
  }

  /** Dispatches one `$/event` notification to the subscription registry. */
  private onWatchEvent(params: Object | null): void {
    const batch: WatchEventBatch | null = parseWatchEvent(params);
    if (batch === null) {
      return;
    }
    const def = this.bySub.get(batch.sub);
    if (def === undefined || !def.active) {
      return;
    }
    if (batch.resync) {
      this.handleResync(def, batch.sub);
      return;
    }
    const rpc = this.rpc;
    // DropOldest (log.watch and dns.watch) reports missing records, not an
    // ended stream. Keep the surviving data and credit even for an empty batch.
    if (batch.dropped > 0) {
      const warning: LogEntry = {
        level: 'warning', time: Date.now(), text: def.method + ' dropped ' + batch.dropped.toString() + ' records'
      };
      try {
        this.emitLog(warning);
      } catch (err) {
        this.log(warning.text);
      }
      if (rpc !== this.rpc || this.bySub.get(batch.sub) !== def) {
        return;
      }
    }
    for (const item of batch.data) {
      if (def.kind === 'delayRun') {
        const event = asRecord(item);
        if (event !== null && event['type'] === 'done') {
          this.unwatch('delayRun');
        }
      }
      try {
        def.onEvent(item);
      } catch (err) {
        // a malformed event must not stop the subscription
      }
      if (rpc !== this.rpc || this.bySub.get(batch.sub) !== def) {
        return;
      }
    }
    const n = def.ledger.onBatchDelivered();
    if (n > 0) {
      this.rpc.notify('$/credit', new Params().set('sub', batch.sub).set('n', n).build());
    }
  }

  /**
   * `{sub, seq, resync: true}`: the core ended this stream (overflow or
   * resync policy) and the held state is stale. Drop the sub and re-open the
   * same watch after WATCH_RESYNC_DELAY_MS; the fresh snapshot resets state.
   */
  private handleResync(def: WatchDef, sub: number): void {
    this.bySub.delete(sub);
    def.sub = -1;
    def.requestId = 0;
    def.ledger.reset();
    if (!def.active) {
      return;
    }
    def.resyncing = true;
    this.scheduleResync(this.rpc, def, WATCH_RESYNC_DELAY_MS);
  }

  private canResync(rpc: JsonRpcClient, def: WatchDef): boolean {
    return rpc === this.rpc && rpc.connected && def.active && def.resyncing &&
      this.watchDefs.get(def.kind) === def && def.sub < 0 && def.requestId === 0;
  }

  private scheduleResync(rpc: JsonRpcClient, def: WatchDef, delay: number): void {
    setTimeout(() => {
      if (!this.canResync(rpc, def)) {
        return;
      }
      this.openWatch(def).catch(() => false).then((opened: boolean) => {
        if (!opened && this.canResync(rpc, def)) {
          this.scheduleResync(rpc, def, Math.min(delay * 2, 5000));
        }
      });
    }, delay);
  }

  // ---- streams ------------------------------------------------------------

  async watchEngineState(): Promise<boolean> {
    return await this.subscribe('engineState', 'engine.state', null,
      (snapshot: Object | null) => {
        const status = parseEngineStatus(snapshot);
        if (status !== null) {
          this.engineStatus = status;
          this.emitEngineStatus(status);
        }
      },
      (event: Object) => {
        const status = parseEngineStatus(event);
        if (status !== null) {
          this.engineStatus = status;
          this.emitEngineStatus(status);
        }
      });
  }

  async watchTraffic(intervalMs: number = 1000, onlyProxy: boolean = true,
    changesOnly: boolean = false): Promise<boolean> {
    const params = new Params()
      .set('intervalMs', intervalMs)
      .set('maxBatchMs', 0)
      .set('onlyProxy', onlyProxy)
      .set('changesOnly', changesOnly)
      .build();
    return await this.subscribe('traffic', 'traffic.watch', params,
      (snapshot: Object | null) => {
        this.emitTraffic(parseTraffic(snapshot));
      },
      (event: Object) => {
        this.emitTraffic(parseTraffic(event));
      });
  }

  async watchProxies(): Promise<boolean> {
    return await this.subscribe('proxies', 'proxy.watch', null,
      (snapshot: Object | null) => {
        this.proxyState = parseProxyGroups(snapshot);
        this.emitProxies(this.proxyState);
      },
      (event: Object) => {
        const delta: ProxyDelta = parseProxyDelta(event);
        this.proxyState = applyProxyDelta(this.proxyState, delta);
        this.emitProxies(this.proxyState);
      });
  }

  async watchConnections(counters: boolean = true): Promise<boolean> {
    const params = new Params().set('counters', counters).build();
    return await this.subscribe('connections', 'connection.watch', params,
      (snapshot: Object | null) => {
        const snap = parseConnectionSnapshot(snapshot);
        this.emitConnections(snap.connections, null);
      },
      (event: Object) => {
        this.emitConnections(null, parseConnectionDelta(event));
      });
  }

  // A second, disposable feed only updates counters. The session-long
  // history feed remains authoritative for opens, closes and end reasons.
  async watchConnectionCounters(): Promise<boolean> {
    const params = new Params().set('counters', true).build();
    return await this.subscribe('connectionCounters', 'connection.watch', params,
      (snapshot: Object | null) => {
        const delta = emptyConnectionDelta();
        for (const info of parseConnectionSnapshot(snapshot).connections) {
          delta.counters.push({ id: info.id, idNum: info.idNum, upload: info.upload, download: info.download });
        }
        if (delta.counters.length > 0) {
          this.emitConnections(null, delta);
        }
      },
      (event: Object) => {
        const delta = emptyConnectionDelta();
        delta.counters = parseConnectionDelta(event).counters;
        if (delta.counters.length > 0) {
          this.emitConnections(null, delta);
        }
      });
  }

  async watchLogs(level?: string, ignoreLogLevel: boolean = false): Promise<boolean> {
    // refreshAll ensures logging exists. Only an explicit replacement (or restoreLogs
    // after unwatch) should change a filter selected in LogsView.
    const existing = this.watchDefs.get('logs');
    if (level === undefined && !ignoreLogLevel && existing !== undefined && existing.active) {
      if (existing.sub >= 0 || existing.resyncing || existing.requestId > 0 || !this.sessionReady) {
        return existing.sub >= 0;
      }
      return await this.openWatch(existing);
    }
    const p = new Params();
    if (level !== undefined && level !== '') {
      p.set('level', level);
    }
    if (ignoreLogLevel) {
      p.set('ignoreLogLevel', true);
    }
    return await this.subscribe('logs', 'log.watch', p.build(),
      (snapshot: Object | null) => {
        // log.watch has no snapshot
      },
      (event: Object) => {
        const entry = parseLogEntry(event);
        if (entry !== null) {
          this.emitLog(entry);
        }
      });
  }

  async watchDns(): Promise<boolean> {
    return await this.subscribe('dns', 'dns.watch', null,
      (snapshot: Object | null) => {
        const entry = parseDnsEntry(snapshot);
        if (entry !== null) {
          this.emitDns(entry);
        }
      },
      (event: Object) => {
        const entry = parseDnsEntry(event);
        if (entry !== null) {
          this.emitDns(entry);
        }
      });
  }

  async watchRoute(): Promise<boolean> {
    return await this.subscribe('route', 'route.watch', null,
      (snapshot: Object | null) => {
        const stamp = parseRouteStamp(snapshot);
        if (stamp !== null) {
          this.emitRoute(stamp);
        }
      },
      (event: Object) => {
        const stamp = parseRouteStamp(event);
        if (stamp !== null) {
          this.emitRoute(stamp);
        }
      });
  }

  async watchMesh(network: string = 'tailscale'): Promise<boolean> {
    const params = new Params().set('network', network).build();
    return await this.subscribe('mesh', 'mesh.watch', params,
      (snapshot: Object | null) => {
        const status = parseMeshStatus(snapshot);
        if (status !== null) {
          this.emitMesh(status);
        }
      },
      (event: Object) => {
        const status = parseMeshStatus(event);
        if (status !== null) {
          this.emitMesh(status);
        }
      });
  }

  async watchEvents(delays: boolean = false, state: boolean = false): Promise<boolean> {
    const params = new Params().set('delays', delays).set('state', state).build();
    return await this.subscribe('events', 'events.watch', params,
      (snapshot: Object | null) => {
        const ev = parseCoreEvent(snapshot);
        if (ev !== null) {
          this.emitEvent(ev);
        }
      },
      (event: Object) => {
        const ev = parseCoreEvent(event);
        if (ev !== null) {
          this.emitEvent(ev);
        }
      });
  }

  /** Batch delay test stream (`delay.run`): results arrive on the `onDelayRun` sink; ends with `{type:'done'}`. */
  async watchDelayRun(proxies: string[], url?: string, timeout?: number, concurrency?: number,
    expected?: string): Promise<boolean> {
    const p = new Params().set('proxies', proxies);
    if (url !== undefined && url !== '') {
      p.set('url', url);
    }
    if (timeout !== undefined) {
      p.set('timeout', timeout);
    }
    if (concurrency !== undefined) {
      p.set('concurrency', concurrency);
    }
    if (expected !== undefined && expected !== '') {
      p.set('expected', expected);
    }
    return await this.subscribe('delayRun', 'delay.run', p.build(),
      (snapshot: Object | null) => {
        const ev = parseDelayRunEvent(snapshot);
        if (ev !== null) {
          this.emitDelayRun(ev);
        }
      },
      (event: Object) => {
        const ev = parseDelayRunEvent(event);
        if (ev !== null) {
          this.emitDelayRun(ev);
        }
      });
  }

  private emitEngineStatus(status: EngineStatus): void {
    for (const sink of this.engineStatusSinks) {
      sink(status);
    }
  }

  private emitTraffic(traffic: Traffic): void {
    for (const sink of this.trafficSinks) {
      sink(traffic);
    }
  }

  private emitProxies(state: ProxyGroups): void {
    for (const sink of this.proxyStateSinks.slice()) {
      sink(state);
    }
  }

  private emitConnections(snapshot: ConnectionInfo[] | null, delta: ConnectionDelta | null): void {
    for (const sink of this.connectionSinks.slice()) {
      sink(snapshot, delta);
    }
  }

  private emitLog(entry: LogEntry): void {
    for (const sink of this.logSinks) {
      sink(entry);
    }
  }

  private emitDns(entry: DnsEntry): void {
    for (const sink of this.dnsSinks.slice()) {
      sink(entry);
    }
  }

  private emitRoute(stamp: RouteStamp): void {
    for (const sink of this.routeSinks) {
      sink(stamp);
    }
  }

  private emitMesh(status: MeshStatus): void {
    for (const sink of this.meshSinks.slice()) {
      sink(status);
    }
  }

  private emitEvent(event: CoreEvent): void {
    for (const sink of this.eventsSinks) {
      sink(event);
    }
  }

  private emitDelayRun(event: DelayRunEvent): void {
    for (const sink of this.delayRunSinks) {
      sink(event);
    }
  }

  // ---- RPC API surface mirrored from FlClash v0.9.7 -----------------------

  async engineStart(): Promise<boolean> {
    try {
      await this.rpc.call('engine.start');
      return true;
    } catch (err) {
      return false;
    }
  }

  async engineStop(): Promise<boolean> {
    try {
      await this.rpc.call('engine.stop');
      return true;
    } catch (err) {
      return false;
    }
  }

  /** Current engine status (snapshot of the `engine.state` stream). */
  async engineState(): Promise<EngineStatus> {
    const rpc = this.rpc;
    try {
      const status = parseEngineStatus(await this.snapshot('engine.state'));
      if (rpc === this.rpc && rpc.connected && status !== null) {
        this.engineStatus = status;
        return status;
      }
    } catch (err) {
      // fall through
    }
    return { state: 'created', faults: [] };
  }

  async capabilities(): Promise<Object | null> {
    try {
      return await this.request('core.capabilities');
    } catch (err) {
      return null;
    }
  }

  /** core.lastWarnings → warnings (dashboard config-warnings widget, P7). */
  async lastWarnings(): Promise<WarningInfo[]> {
    try {
      return parseWarnings(await this.request('core.lastWarnings'));
    } catch (err) {
      return [];
    }
  }

  /** core.stats {view?: "summary"|"detail"} → typed CoreStats (rss, process, connections.open, ...). */
  async stats(view?: string): Promise<CoreStats> {
    try {
      let params: RpcParams | null = null;
      if (view !== undefined && view !== '') {
        params = new Params().set('view', view).build();
      }
      return parseCoreStats(await this.request('core.stats', params));
    } catch (err) {
      return { rss: 0 };
    }
  }

  /** config.general → full GeneralState (all keys of the pin schema). */
  async general(): Promise<GeneralState | null> {
    try {
      return parseGeneralState(await this.request('config.general'));
    } catch (err) {
      return null;
    }
  }

  /**
   * Applies a profile file as the active config (`config.apply`).
   * Params: {source: {whole: {path, selection, options, tailscaleInbound?}}}
   * (concord schema/api.json ApplySource.whole).
   * Result: {warnings, compose?, digest}.
   */
  async applyConfig(profilePath: string, selection: Record<string, Object>): Promise<Object | null> {
    const whole: RpcParams = new Params()
      .set('path', profilePath)
      .set('selection', selection)
      .set('options', new Params().build())
      .set('tailscaleInbound', new Params().build())
      .build();
    const source: RpcParams = new Params().set('whole', whole).build();
    return await this.rpc.call('config.apply', new Params().set('source', source).build(), CONFIG_APPLY_TIMEOUT_MS);
  }

  /**
   * Applies a Recipe (`config.apply source.compose`, P15/WS3):
   * {compose: {compose: <Recipe JSON>, selection, options, host?, tailscaleInbound?}}.
   */
  async applyCompose(recipe: RpcParams, selection: Record<string, Object>): Promise<Object | null> {
    const compose: RpcParams = new Params()
      .set('compose', RecipeHooks.forApply(recipe))
      .set('selection', selection)
      .set('options', RecipeHooks.applyOptions())
      .set('tailscaleInbound', RecipeHooks.tailscaleInbound())
      .build();
    const source: RpcParams = new Params().set('compose', compose).build();
    return await this.rpc.call('config.apply', new Params().set('source', source).build(), CONFIG_APPLY_TIMEOUT_MS);
  }

  /**
   * Hand an inherited TUN descriptor to the core.
   * Params: {source: {kind: 'inherited', handle: u64}, mtu?, address?: string[], dns?: string[]}.
   * `handle` is the u64 returned by concord_adopt_fd (native.adoptFd).
   * On success the core starts the inherited TUN and the engine.
   */
  async tunStart(handle: number, mtu: number, addresses: string[], dns: string[]): Promise<void> {
    const source: RpcParams = new Params().set('kind', 'inherited').set('handle', handle).build();
    await this.rpc.call('tun.start', new Params()
      .set('source', source)
      .set('mtu', mtu)
      .set('address', addresses)
      .set('dns', dns)
      .build(), 30000);
  }

  /** tun.stop: releases the host-owned TUN inside the core and stops the engine. */
  async tunStop(): Promise<void> {
    await this.rpc.call('tun.stop');
  }

  async patchConfig(patch: RpcParams): Promise<Object | null> {
    return await this.rpc.call('config.patch', patch);
  }

  async decryptConfig(profilePath: string, key: string): Promise<Object | null> {
    const profile: RpcParams = new Params().set('path', profilePath).build();
    return await this.rpc.call('config.decrypt', new Params().set('profile', profile).set('key', key).build());
  }

  /** profile.preview {compose: <Recipe JSON>, document?} (P20; param is a Recipe, not a path). */
  async previewProfile(compose: RpcParams, document: boolean = false): Promise<Object | null> {
    const params = new Params().set('compose', compose);
    if (document) {
      params.set('document', true);
    }
    return await this.rpc.call('profile.preview', params.build());
  }

  /** profile.clearEffect {profileId: int64} — the profile id is a JSON number, not a string. */
  async clearProfileEffect(profileId: number): Promise<void> {
    await this.rpc.call('profile.clearEffect', new Params().set('profileId', profileId).build());
  }

  /** proxy.select {group, proxy} → {changed, seq}. */
  async selectProxy(group: string, proxy: string): Promise<boolean> {
    const result = await this.rpc.call('proxy.select', new Params().set('group', group).set('proxy', proxy).build());
    const rec = asRecord(result);
    return rec !== null && rec['changed'] === true;
  }

  async proxyDefinition(name: string): Promise<Object | null> {
    try {
      const result = asRecord(await this.rpc.call('proxy.definition', new Params().set('name', name).build()));
      if (result === null) {
        return null;
      }
      const proxy = result['proxy'];
      return proxy !== undefined ? proxy as Object : null;
    } catch (err) {
      if (err instanceof RpcError && (err as RpcError).kind === 'not_found') {
        return null;
      }
      throw err as Error;
    }
  }

  /** proxy.groups (unary) → ProxyGroups. */
  async proxyGroups(): Promise<ProxyGroups> {
    try {
      return parseProxyGroups(await this.request('proxy.groups'));
    } catch (err) {
      return emptyProxyGroups();
    }
  }

  /** proxy.states {names?} → per-proxy delay history/alive (P/X8). */
  async proxyStates(names?: string[]): Promise<ProxyState[]> {
    try {
      let params: RpcParams | null = null;
      if (names !== undefined && names.length > 0) {
        params = new Params().set('names', names).build();
      }
      return parseProxyStates(await this.request('proxy.states', params));
    } catch (err) {
      return [];
    }
  }

  /**
   * delay.test {proxy, url?, timeout?, expected?} → DelayResult.value:
   * ms when positive, -1 timeout, -2 failure.
   */
  async delayTest(proxy: string, url: string = 'https://www.gstatic.com/generate_204',
    timeout: number = 5000, expected?: string): Promise<number> {
    const p = new Params().set('proxy', proxy).set('url', url).set('timeout', timeout);
    if (expected !== undefined && expected !== '') {
      p.set('expected', expected);
    }
    const result: DelayResult | null = parseDelayResult(await this.request('delay.test', p.build(), timeout + 5000));
    return result !== null ? result.value : -2;
  }

  /** rule.list → RuleEntry[] ({type, payload, target}). */
  async listRuleEntries(): Promise<RuleEntry[]> {
    try {
      return parseRuleList(await this.request('rule.list'));
    } catch (err) {
      return [];
    }
  }

  /** rule.list mapped to flat UI rows (index/type/payload/proxy; connection detail). */
  async listRules(): Promise<RuleItem[]> {
    return toRuleItems(await this.listRuleEntries());
  }

  /** connection.close {ids:[u64]}. */
  async closeConnections(ids: number[]): Promise<void> {
    await this.rpc.call('connection.close', new Params().set('ids', ids).build());
  }

  /** connection.close {all:true}. */
  async closeAllConnections(): Promise<void> {
    await this.rpc.call('connection.close', new Params().set('all', true).build());
  }

  async clearDnsCache(): Promise<void> {
    await this.rpc.call('dns.clearCache');
  }

  async resetNetwork(): Promise<void> {
    await this.rpc.call('network.reset');
  }

  async geoUpdate(kind: string): Promise<void> {
    await this.rpc.call('geo.update', new Params().set('type', kind).build());
  }

  async providerList(): Promise<Object | null> {
    return await this.rpc.call('provider.list');
  }

  async providerUpdate(name: string): Promise<void> {
    await this.rpc.call('provider.update', new Params().set('name', name).build());
  }

  /** convert.decodeLinks {lines: string[]} → {results: [[proxy...], ...]} (param is `lines`, not `links`). */
  async decodeLinks(lines: string[]): Promise<Object | null> {
    return await this.rpc.call('convert.decodeLinks', new Params().set('lines', lines).build());
  }
}

export function findSelectedNode(groups: ProxyGroup[]): ProxyNode | null {
  for (const g of groups) {
    if (g.type === 'Selector' || g.type === 'URLTest' || g.type === 'Fallback') {
      for (const node of g.nodes) {
        if (node.name === g.now) {
          return node;
        }
      }
    }
  }
  return null;
}
