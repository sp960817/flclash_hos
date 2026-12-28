/**
 * High-level client for the Concord core (concord-net/concord @ 75f4014).
 *
 * Two ways to reach the core:
 *  - In-process: the NAPI bridge (`libconcord.so`) starts the core in the
 *    current process (concord_start) and opens a JSON-RPC session listener
 *    (concord_listen) on a unix socket; this class dials it with JsonRpcClient.
 *  - External: `connectExternal(path, token)` dials a listener owned by
 *    another process (the VPN extension process owns the TUN + core).
 *
 * RPC method names and parameter shapes follow FlClash v0.9.7
 * lib/core/api/rpc_core_api.dart.
 */
import native from 'libconcordbridge.so';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { JsonRpcClient, RpcParams, bytesToHex } from './JsonRpc';
import {
  ConnectionItem,
  CoreState,
  CoreStats,
  EngineState,
  GeneralState,
  LogItem,
  ProxyGroup,
  ProxyNode,
  RpcError,
  RuleItem,
  TrafficSample,
  parseTraffic
} from './Models';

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

export type CoreStateListener = (state: CoreState, detail: string) => void;
export type LogSink = (log: LogItem) => void;
export type TrafficSink = (sample: TrafficSample) => void;
export type ProxiesSink = (groups: ProxyGroup[], selectedOnly: boolean) => void;
export type ConnectionsSink = (items: ConnectionItem[], reset: boolean) => void;

function asRecord(value: Object | null | undefined): Record<string, Object> | null {
  if (value === null || value === undefined) {
    return null;
  }
  return value as Record<string, Object>;
}

function str(value: Object | undefined, fallback: string): string {
  if (value === undefined || value === null) {
    return fallback;
  }
  return String(value);
}

function num(value: Object | undefined, fallback: number): number {
  if (value === undefined || value === null) {
    return fallback;
  }
  const n = Number(value);
  return isFinite(n) ? n : fallback;
}

export function parseProxyGroups(result: Object | null): ProxyGroup[] {
  const groups: ProxyGroup[] = [];
  const rec = asRecord(result);
  if (rec === null) {
    return groups;
  }
  // Snapshot shape: {proxies: [...groups]} or the array itself.
  let rawGroups: Object[] = [];
  const container = rec['proxies'];
  if (container !== undefined && Array.isArray(container)) {
    rawGroups = container as Object[];
  } else if (Array.isArray(result)) {
    rawGroups = result as Object[];
  }
  for (const raw of rawGroups) {
    const g = asRecord(raw);
    if (g === null) {
      continue;
    }
    const group: ProxyGroup = {
      name: str(g['name'], ''),
      type: str(g['type'], 'Selector'),
      now: str(g['now'], ''),
      nodes: []
    };
    const all = g['all'];
    if (all !== undefined && Array.isArray(all)) {
      for (const nodeName of all as Object[]) {
        group.nodes.push({ name: String(nodeName), type: 'node', selected: String(nodeName) === group.now });
      }
    }
    groups.push(group);
  }
  return groups;
}

export function parseRules(result: Object | null): RuleItem[] {
  const rules: RuleItem[] = [];
  if (result === null) {
    return rules;
  }
  let raw: Object[] = [];
  if (Array.isArray(result)) {
    raw = result as Object[];
  } else {
    const rec = result as Record<string, Object>;
    const rulesField = rec['rules'];
    if (rulesField !== undefined && Array.isArray(rulesField)) {
      raw = rulesField as Object[];
    }
  }
  let idx = 0;
  for (const item of raw) {
    if (typeof item === 'string') {
      const parts = (item as string).split(',');
      rules.push({
        index: idx++,
        type: parts.length > 0 ? parts[0] : '',
        payload: parts.length > 1 ? parts[1] : '',
        proxy: parts.length > 2 ? parts.slice(2).join(',') : ''
      });
    } else {
      const r = asRecord(item);
      if (r === null) {
        continue;
      }
      rules.push({
        index: num(r['index'] as Object | undefined, idx++),
        type: str(r['type'], ''),
        payload: str(r['payload'], ''),
        proxy: str(r['proxy'], str(r['target'], ''))
      });
    }
  }
  return rules;
}

export function parseConnection(rec: Record<string, Object>): ConnectionItem {
  const chains: string[] = [];
  const rawChains = rec['chains'];
  if (rawChains !== undefined && Array.isArray(rawChains)) {
    for (const c of rawChains as Object[]) {
      chains.push(String(c));
    }
  }
  return {
    id: str(rec['id'], ''),
    host: str(rec['host'], str(rec['domain'], str(rec['destinationIP'], 'unknown'))),
    destinationIP: str(rec['destinationIP'], ''),
    destinationPort: str(rec['destinationPort'], ''),
    network: str(rec['network'], ''),
    type: str(rec['type'], ''),
    rule: str(rec['rule'], ''),
    rulePayload: str(rec['rulePayload'], ''),
    proxyName: str(rec['proxyName'], str(rec['chain'], '')),
    chains: chains,
    upload: num(rec['upload'], 0),
    download: num(rec['download'], 0),
    start: str(rec['start'], '')
  };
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
  private state: CoreState = 'disconnected';
  private detail: string = '';
  private stateListeners: CoreStateListener[] = [];
  private logSinks: LogSink[] = [];
  private trafficSinks: TrafficSink[] = [];
  private proxySinks: ProxiesSink[] = [];
  private connectionSinks: ConnectionsSink[] = [];
  private groups: ProxyGroup[] = [];
  private socketPath: string = '';
  private token: string = '';
  private usingNative: boolean = false;
  private connectedOnce: boolean = false;
  private helloInfo: Object | null = null;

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

  onLog(sink: LogSink): void {
    this.logSinks.push(sink);
  }

  onTraffic(sink: TrafficSink): void {
    this.trafficSinks.push(sink);
  }

  onProxies(sink: ProxiesSink): void {
    this.proxySinks.push(sink);
  }

  onConnections(sink: ConnectionsSink): void {
    this.connectionSinks.push(sink);
  }

  /**
   * Starts the core in this process (NAPI) and dials its JSON-RPC listener.
   * Returns true when the session is up and core.init succeeded.
   */
  async startLocal(filesDir: string): Promise<boolean> {
    if (this.state === 'connected') {
      return true;
    }
    if (this.state === 'connecting') {
      return false;
    }
    this.setState('connecting', 'starting core');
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
    this.socketPath = filesDir + '/concord.sock';
    this.token = this.makeToken();
    const startRet = native.startCore();
    if (startRet !== 0) {
      this.setState('error', 'concord_start failed: ' + native.lastError());
      return false;
    }
    const listenRet = native.listenStart(this.socketPath, this.token);
    if (listenRet !== 0) {
      this.setState('error', 'concord_listen failed (' + listenRet.toString() + '): ' + native.lastError());
      return false;
    }
    this.usingNative = true;
    return await this.dial(this.socketPath, this.token, filesDir);
  }

  /** Dials an externally owned listener (e.g. the VPN extension's core process). */
  async connectExternal(path: string, token: string, filesDir: string): Promise<boolean> {
    this.socketPath = path;
    this.token = token;
    this.usingNative = false;
    this.setState('connecting', 'dialing ' + path);
    return await this.dial(path, token, filesDir);
  }

  /** TCP fallback for a core listening on localhost (desktop daemon). */
  async connectTcp(host: string, port: number, token: string, filesDir: string): Promise<boolean> {
    this.setState('connecting', 'dialing tcp ' + host + ':' + port.toString());
    this.rpc.setNotificationListener((method: string, params: Object | null) => {
      this.onNotification(method, params);
    });
    this.rpc.setDisconnectListener(() => {
      if (this.state === 'connected') {
        this.setState('disconnected', 'core session closed');
      }
    });
    try {
      await this.rpc.connectTcp(host, port, token);
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'tcp connect failed';
      this.setState('error', msg);
      return false;
    }
    return await this.afterHandshake(filesDir);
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

  private async dial(path: string, token: string, filesDir: string): Promise<boolean> {
    const client = new JsonRpcClient();
    this.rpc = client;
    client.setNotificationListener((method: string, params: Object | null) => {
      this.onNotification(method, params);
    });
    client.setDisconnectListener(() => {
      if (this.state === 'connected') {
        this.setState('disconnected', 'core session closed');
      }
    });
    try {
      await client.connectUnix(path, token);
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'ipc connect failed';
      this.setState('error', 'ipc connect failed: ' + msg);
      return false;
    }
    return await this.afterHandshake(filesDir);
  }

  private async afterHandshake(filesDir: string): Promise<boolean> {
    // Session flow (concord .agents/embedding.md): core.hello first, then core.init.
    try {
      const range: RpcParams = new Params().set('min', 1).set('max', 1).build();
      const client: RpcParams = new Params().set('name', 'FlClash-HarmonyOS').set('version', '0.9.7').build();
      this.helloInfo = await this.rpc.call('core.hello',
        new Params().set('protocol', range).set('client', client).build());
    } catch (err) {
      // A core that rejects hello cannot serve this client; core.init below gates usability.
    }
    try {
      await this.rpc.call('core.init', new Params().set('home', filesDir).set('sdkInt', 26).build());
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'core.init failed';
      this.setState('error', 'core.init failed: ' + msg);
      return false;
    }
    this.connectedOnce = true;
    this.setState('connected', this.usingNative ? 'in-process core' : 'external core');
    return true;
  }

  /** Sends a raw JSON-RPC request. Exposed for advanced/experimental methods. */
  request(method: string, params?: RpcParams | null, timeoutMs?: number): Promise<Object | null> {
    return this.rpc.call(method, params, timeoutMs);
  }

  isConnected(): boolean {
    return this.rpc.connected && this.state === 'connected';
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

  async engineState(): Promise<EngineState> {
    try {
      const result = asRecord(await this.rpc.call('engine.state'));
      if (result === null) {
        return { running: false };
      }
      return { running: result['running'] === true, mode: str(result['mode'], '') };
    } catch (err) {
      return { running: false };
    }
  }

  async capabilities(): Promise<Object | null> {
    try {
      return await this.rpc.call('core.capabilities');
    } catch (err) {
      return null;
    }
  }

  async stats(): Promise<CoreStats> {
    try {
      const rec = asRecord(await this.rpc.call('core.stats'));
      if (rec === null) {
        return {};
      }
      return {
        uptimeMs: num(rec['uptimeMs'], num(rec['uptime'], 0)),
        memoryBytes: num(rec['memoryBytes'], num(rec['memory'], 0)),
        connections: num(rec['connections'], 0)
      };
    } catch (err) {
      return {};
    }
  }

  async general(): Promise<GeneralState | null> {
    try {
      const rec = asRecord(await this.rpc.call('config.general'));
      if (rec === null) {
        return null;
      }
      const tunObj = rec['tun'] !== undefined && rec['tun'] !== null ? asRecord(rec['tun'] as Object) : null;
      return {
        tun: tunObj !== null && tunObj['enable'] === true,
        dns: '',
        port: num(rec['mixedPort'], num(rec['port'], 0)),
        mode: str(rec['mode'], ''),
        raw: JSON.stringify(rec)
      };
    } catch (err) {
      return null;
    }
  }

  /**
   * Applies a profile file as the active config (`config.apply`).
   * Params: {source: {whole: {path, selection, options, host?, tailscaleInbound?}}}
   * (concord schema/api.json ApplySource.whole; host absent keeps current host settings).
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
    return await this.rpc.call('config.apply', new Params().set('source', source).build(), 30000);
  }

  /**
   * Hand an inherited TUN descriptor to the core.
   * Params: {source: {kind: 'inherited', handle: u64}, mtu?, address?: string[], dns?: string[]}.
   * `handle` is the u64 returned by concord_adopt_fd (native.adoptFd).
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

  async patchConfig(patch: RpcParams): Promise<Object | null> {
    return await this.rpc.call('config.patch', patch);
  }

  async decryptConfig(profilePath: string, key: string): Promise<Object | null> {
    const profile: RpcParams = new Params().set('path', profilePath).build();
    return await this.rpc.call('config.decrypt', new Params().set('profile', profile).set('key', key).build());
  }

  async previewProfile(profilePath: string): Promise<Object | null> {
    const profile: RpcParams = new Params().set('path', profilePath).build();
    return await this.rpc.call('profile.preview', new Params().set('profile', profile).build());
  }

  async clearProfileEffect(profileId: string): Promise<void> {
    await this.rpc.call('profile.clearEffect', new Params().set('profileId', profileId).build());
  }

  async watchProxies(): Promise<ProxyGroup[]> {
    const result = await this.rpc.call('proxy.watch');
    const groups = parseProxyGroups(result);
    if (groups.length > 0) {
      this.groups = groups;
      this.notifyProxy(groups, true);
    }
    return groups;
  }

  async selectProxy(group: string, proxy: string): Promise<boolean> {
    const result = await this.rpc.call('proxy.select', new Params().set('group', group).set('proxy', proxy).build());
    const rec = asRecord(result);
    const changed = rec !== null && rec['changed'] === true;
    if (changed) {
      for (const g of this.groups) {
        if (g.name === group) {
          g.now = proxy;
          for (const node of g.nodes) {
            node.selected = node.name === proxy;
          }
        }
      }
      this.notifyProxy(this.groups, true);
    }
    return changed;
  }

  async proxyDefinition(name: string): Promise<Object | null> {
    try {
      return await this.rpc.call('proxy.definition', new Params().set('name', name).build());
    } catch (err) {
      if (err instanceof RpcError && err.code === 'not_found') {
        return null;
      }
      throw err as Error;
    }
  }

  async delayTest(proxy: string, url: string = 'https://www.gstatic.com/generate_204', timeout: number = 5000):
    Promise<number> {
    const result = await this.rpc.call('delay.test',
      new Params().set('proxy', proxy).set('url', url).set('timeout', timeout).build(), timeout + 5000);
    const rec = asRecord(result);
    if (rec === null) {
      return -1;
    }
    // DelayResult: {name, url, value} — value is ms when positive, -1 timeout, -2 failure.
    const delay = num(rec['value'], -2);
    if (delay > 0) {
      this.updateNodeDelay(proxy, delay);
    }
    return delay;
  }

  private updateNodeDelay(name: string, delay: number): void {
    for (const g of this.groups) {
      for (const node of g.nodes) {
        if (node.name === name) {
          node.delay = delay;
          node.alive = delay > 0;
        }
      }
    }
    this.notifyProxy(this.groups, true);
  }

  async listRules(): Promise<RuleItem[]> {
    try {
      return parseRules(await this.rpc.call('rule.list'));
    } catch (err) {
      return [];
    }
  }

  async watchConnections(): Promise<void> {
    await this.rpc.call('connection.watch', new Params().set('counters', true).build());
  }

  /** Closes connections by id: {ids:[u64]} (concord ConnectionCloseParams). */
  async closeConnections(ids: number[]): Promise<void> {
    await this.rpc.call('connection.close', new Params().set('ids', ids).build());
  }

  /** Closes every connection: {all:true}. */
  async closeAllConnections(): Promise<void> {
    await this.rpc.call('connection.close', new Params().set('all', true).build());
  }

  async watchLogs(): Promise<void> {
    await this.rpc.call('log.watch', new Params().build());
  }

  async watchTraffic(intervalMs: number = 1000): Promise<void> {
    await this.rpc.call('traffic.watch', new Params().set('intervalMs', intervalMs).set('onlyProxy', true).build());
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

  async decodeLinks(links: string[]): Promise<Object | null> {
    return await this.rpc.call('convert.decodeLinks', new Params().set('links', links).build());
  }

  // ---- Notifications (server -> client) -----------------------------------

  private notifyProxy(groups: ProxyGroup[], reset: boolean): void {
    for (const sink of this.proxySinks) {
      sink(groups, reset);
    }
  }

  private onNotification(method: string, params: Object | null): void {
    if (method.indexOf('traffic') >= 0) {
      const rec = asRecord(params);
      if (rec !== null) {
        const sample = parseTraffic(rec);
        for (const sink of this.trafficSinks) {
          sink(sample);
        }
      }
      return;
    }
    if (method.indexOf('log') >= 0) {
      const rec = asRecord(params);
      if (rec !== null) {
        const log: LogItem = {
          time: num(rec['time'], Date.now()),
          level: str(rec['level'], 'info').toLowerCase(),
          message: str(rec['message'], str(rec['payload'], ''))
        };
        for (const sink of this.logSinks) {
          sink(log);
        }
      }
      return;
    }
    if (method.indexOf('connection') >= 0) {
      this.handleConnectionEvent(params);
      return;
    }
    if (method.indexOf('proxy') >= 0) {
      this.handleProxyEvent(params);
    }
  }

  private handleProxyEvent(params: Object | null): void {
    const rec = asRecord(params);
    if (rec === null) {
      return;
    }
    const snapshot = rec['snapshot'];
    if (snapshot !== null && snapshot !== undefined) {
      const groups = parseProxyGroups(snapshot as Object);
      if (groups.length > 0) {
        this.groups = groups;
        this.notifyProxy(groups, true);
        return;
      }
    }
    // Delta: {group, now} or {name, now}
    const groupName = str(rec['group'], str(rec['name'], ''));
    if (groupName !== '') {
      const now = str(rec['now'], str(rec['proxy'], ''));
      for (const g of this.groups) {
        if (g.name === groupName) {
          g.now = now;
          for (const node of g.nodes) {
            node.selected = node.name === now;
          }
        }
      }
      this.notifyProxy(this.groups, true);
    }
  }

  private handleConnectionEvent(params: Object | null): void {
    const rec = asRecord(params);
    if (rec === null) {
      return;
    }
    const snapshot = rec['snapshot'];
    if (snapshot !== null && snapshot !== undefined) {
      const snap = asRecord(snapshot as Object);
      const items: ConnectionItem[] = [];
      if (snap !== null) {
        const listField = snap['connections'];
        if (listField !== undefined && Array.isArray(listField)) {
          for (const raw of listField as Object[]) {
            const c = asRecord(raw);
            if (c !== null) {
              items.push(parseConnection(c));
            }
          }
        }
      }
      for (const sink of this.connectionSinks) {
        sink(items, true);
      }
      return;
    }
    // Delta event: upsert (has id + host) or close (has id only).
    const id = str(rec['id'], '');
    if (id === '') {
      return;
    }
    if (rec['host'] !== undefined || rec['destinationIP'] !== undefined || rec['chains'] !== undefined) {
      for (const sink of this.connectionSinks) {
        sink([parseConnection(rec)], false);
      }
    } else if (rec['closed'] === true || rec['type'] === 'close') {
      for (const sink of this.connectionSinks) {
        sink([{ id: id, host: '', destinationPort: '', network: '', type: 'close', rule: '', rulePayload: '', upload: 0, download: 0, start: '' }], false);
      }
    }
  }

  /** Tears the session down (and stops the in-process listener if we started it). */
  stop(): void {
    try {
      if (this.usingNative) {
        native.listenStop();
      }
    } catch (err) {
      // ignore
    }
    this.rpc.close();
    this.setState('disconnected', 'stopped');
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
