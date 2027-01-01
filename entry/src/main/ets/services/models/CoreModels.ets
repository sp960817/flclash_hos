/**
 * Concord core protocol models + pure parsers (WS0).
 *
 * Every DTO here mirrors the Rust definitions of concord @ c6d556a
 * (crates/proto/src/types/*.rs, regenerated into schema/api.json with
 * camelCase field names). All functions in this file are PURE: no HarmonyOS
 * kit imports, no globals. That lets `tools/protocol_check.mjs` copy this
 * file to a `.ts` and unit-check the parsers in Node against payloads taken
 * from concord's own tests (crates/rpc/tests/rpc.rs, crates/proto/src/tests.rs,
 * crates/controller/src/shapes.rs, crates/ipc/tests/socket.rs).
 *
 * Keep this file free of ArkTS-only syntax that Node's type stripping cannot
 * erase (no enums, no namespaces, no parameter properties, no decorators).
 */

/** Connection state of the single ConcordCore session. */
export type CoreState = 'disconnected' | 'connecting' | 'connected' | 'error';

// ---------------------------------------------------------------------------
// RPC error (concord schema/api.json ErrorObject {code, message, data: ErrorData}).
// `data.kind` is the stable machine-readable code:
// invalid_params | unsupported | not_found | rejected | conflict | cancelled |
// timeout | unavailable | payload_too_large | internal
// ---------------------------------------------------------------------------

export class RpcError extends Error {
  /** error.data.kind, e.g. 'not_found'. The field to branch on. */
  kind: string;
  /** Numeric JSON-RPC code (e.g. -32010 for not_found). */
  code: number;
  /** The whole error.data object (kind + kind-specific fields), or null. */
  data: Record<string, Object> | null;

  constructor(message: string, kind: string, code: number, data: Record<string, Object> | null) {
    super(message);
    this.name = 'RpcError';
    this.kind = kind;
    this.code = code;
    this.data = data;
  }
}

/** Builds an RpcError from the JSON-RPC `error` object. */
export function parseRpcError(errorObj: Object | null): RpcError {
  const rec = asRecord(errorObj);
  if (rec === null) {
    return new RpcError('RPC error', 'internal', -32603, null);
  }
  const code = recNum(rec, 'code', -32603);
  const message = recStr(rec, 'message', 'RPC error');
  const data = asRecord(rec['data']);
  let kind = data !== null ? recStr(data, 'kind', '') : '';
  if (kind === '') {
    kind = 'internal';
  }
  return new RpcError(message, kind, code, data);
}

// ---------------------------------------------------------------------------
// Generic JSON helpers (ArkTS has no `any`; parsed JSON arrives as Object).
// ---------------------------------------------------------------------------

export function asRecord(value: Object | null | undefined): Record<string, Object> | null {
  if (value === null || value === undefined) {
    return null;
  }
  if (typeof value !== 'object') {
    return null;
  }
  if (Array.isArray(value)) {
    return null;
  }
  return value as Record<string, Object>;
}

export function asObjectArray(value: Object | null | undefined): Object[] {
  if (value === null || value === undefined || !Array.isArray(value)) {
    return [];
  }
  return value as Object[];
}

export function recStr(rec: Record<string, Object>, key: string, fallback: string): string {
  const v = rec[key];
  if (v === undefined || v === null) {
    return fallback;
  }
  if (typeof v === 'string') {
    return v as string;
  }
  return String(v);
}

export function recOptStr(rec: Record<string, Object>, key: string): string | undefined {
  const v = rec[key];
  if (v === undefined || v === null) {
    return undefined;
  }
  if (typeof v === 'string') {
    return v as string;
  }
  return String(v);
}

export function recNum(rec: Record<string, Object>, key: string, fallback: number): number {
  const v = rec[key];
  if (v === undefined || v === null) {
    return fallback;
  }
  const n = Number(v);
  return isFinite(n) ? n : fallback;
}

export function recOptNum(rec: Record<string, Object>, key: string): number | undefined {
  const v = rec[key];
  if (v === undefined || v === null) {
    return undefined;
  }
  const n = Number(v);
  return isFinite(n) ? n : undefined;
}

export function recBool(rec: Record<string, Object>, key: string, fallback: boolean): boolean {
  const v = rec[key];
  if (v === undefined || v === null) {
    return fallback;
  }
  if (typeof v === 'boolean') {
    return v as boolean;
  }
  return fallback;
}

export function recStrArray(rec: Record<string, Object>, key: string): string[] {
  const out: string[] = [];
  for (const item of asObjectArray(rec[key])) {
    if (item !== null && item !== undefined) {
      out.push(String(item));
    }
  }
  return out;
}

export function recNumArray(rec: Record<string, Object>, key: string): number[] {
  const out: number[] = [];
  for (const item of asObjectArray(rec[key])) {
    const n = Number(item);
    if (isFinite(n)) {
      out.push(n);
    }
  }
  return out;
}

export function recStrMap(rec: Record<string, Object>, key: string): Record<string, string> {
  const out: Record<string, string> = {};
  const m = asRecord(rec[key]);
  if (m === null) {
    return out;
  }
  const keys = Object.keys(m);
  for (const k of keys) {
    const v = m[k];
    if (v !== undefined && v !== null) {
      out[k] = String(v);
    }
  }
  return out;
}

function optRecord(rec: Record<string, Object>, key: string): Record<string, Object> | null {
  return asRecord(rec[key]);
}

function optRecords(rec: Record<string, Object>, key: string): Record<string, Object>[] {
  const out: Record<string, Object>[] = [];
  for (const item of asObjectArray(rec[key])) {
    const r = asRecord(item);
    if (r !== null) {
      out.push(r);
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// Stream layer (concord crates/rpc/src/session.rs, pump.rs, envelope.rs).
//   *.watch result:            {"sub": N, "snapshot": ...}   (snapshot optional)
//   $/event notification:      {"sub": N, "seq": S, "data": [...], "dropped"?: D}
//   resync frame:              {"sub": N, "seq": S, "resync": true}  (then the stream ends)
//   client -> core:            $/credit {"sub": N, "n": batches}
//                              $/cancel {"id": <request id of the watch call>}
// ---------------------------------------------------------------------------

export const WATCH_INITIAL_CREDIT: number = 4;
export const WATCH_CREDIT_REFILL_AT: number = 2;
export const WATCH_RESYNC_DELAY_MS: number = 50;

export interface WatchOpen {
  sub: number;
  snapshot: Object | null;
  hasSnapshot: boolean;
}

/** Parses the result of a *.watch call. Returns null when it carries no sub id. */
export function parseWatchOpen(result: Object | null): WatchOpen | null {
  const rec = asRecord(result);
  if (rec === null) {
    return null;
  }
  const subRaw = rec['sub'];
  if (typeof subRaw !== 'number') {
    return null;
  }
  const sub = Number(subRaw);
  if (!Number.isSafeInteger(sub) || sub < 0) {
    return null;
  }
  const hasSnapshot = rec['snapshot'] !== undefined && rec['snapshot'] !== null;
  return {
    sub: sub,
    snapshot: hasSnapshot ? rec['snapshot'] as Object : null,
    hasSnapshot: hasSnapshot
  };
}

export interface WatchEventBatch {
  sub: number;
  seq: number;
  resync: boolean;
  dropped: number;
  data: Object[];
}

/** Parses $/event params. Returns null when they are not a batch for a sub. */
export function parseWatchEvent(params: Object | null): WatchEventBatch | null {
  const rec = asRecord(params);
  if (rec === null) {
    return null;
  }
  const subRaw = rec['sub'];
  if (typeof subRaw !== 'number') {
    return null;
  }
  const sub = Number(subRaw);
  if (!Number.isSafeInteger(sub) || sub < 0) {
    return null;
  }
  const resync = recBool(rec, 'resync', false);
  return {
    sub: sub,
    seq: recNum(rec, 'seq', 0),
    resync: resync,
    dropped: recNum(rec, 'dropped', 0),
    data: resync ? [] : asObjectArray(rec['data'])
  };
}

/**
 * Credit bookkeeping of one subscription, mirroring FlClash v0.9.7
 * lib/core/api/core_watch.dart (_Watch._deliver / _refill / _resume):
 *  - the watch is opened with `credit: 0`; once opened the client grants
 *    WATCH_INITIAL_CREDIT badges;
 *  - each consumed batch is owed back; once WATCH_CREDIT_REFILL_AT batches are
 *    owed (and the consumer is not paused) the client sends `$/credit {sub, n}`.
 */
export class CreditLedger {
  owed: number = 0;
  paused: boolean = false;

  /** Records one consumed batch; returns n>0 when a $/credit must be sent. */
  onBatchDelivered(): number {
    this.owed += 1;
    if (this.paused || this.owed < WATCH_CREDIT_REFILL_AT) {
      return 0;
    }
    const n = this.owed;
    this.owed = 0;
    return n;
  }

  /** Resumes after pause; returns owed batches to grant as credit (0 = none). */
  onResume(): number {
    this.paused = false;
    const n = this.owed;
    this.owed = 0;
    return n;
  }

  reset(): void {
    this.owed = 0;
  }
}

// ---------------------------------------------------------------------------
// proxy.watch: snapshot ProxyGroups {order, groups, nodes}; event ProxyDelta
// {order?, groups?, nodes?, removed?} (crates/proto/src/types/proxy.rs).
// ---------------------------------------------------------------------------

export interface GroupInfo {
  name: string;
  type: string;
  now?: string;
  all?: string[];
  testUrl: string;
  expectedStatus?: string;
  fixed?: string;
  hidden: boolean;
  icon: string;
  emptyFallback: string;
}

export interface NodeInfo {
  name: string;
  type: string;
  provider?: string;
  unavailable?: string;
  dialerProxy?: string;
}

export interface ProxyGroups {
  order: string[];
  groups: GroupInfo[];
  nodes: NodeInfo[];
}

export interface ProxyDelta {
  order?: string[];
  groups?: GroupInfo[];
  nodes?: NodeInfo[];
  removed?: string[];
}

export function emptyProxyGroups(): ProxyGroups {
  return { order: [], groups: [], nodes: [] };
}

export function parseGroupInfo(rec: Record<string, Object>): GroupInfo {
  const g: GroupInfo = {
    name: recStr(rec, 'name', ''),
    type: recStr(rec, 'type', ''),
    testUrl: recStr(rec, 'testUrl', ''),
    hidden: recBool(rec, 'hidden', false),
    icon: recStr(rec, 'icon', ''),
    emptyFallback: recStr(rec, 'emptyFallback', '')
  };
  const now = recOptStr(rec, 'now');
  if (now !== undefined) {
    g.now = now;
  }
  if (rec['all'] !== undefined && rec['all'] !== null) {
    g.all = recStrArray(rec, 'all');
  }
  const expected = recOptStr(rec, 'expectedStatus');
  if (expected !== undefined) {
    g.expectedStatus = expected;
  }
  const fixed = recOptStr(rec, 'fixed');
  if (fixed !== undefined) {
    g.fixed = fixed;
  }
  return g;
}

export function parseNodeInfo(rec: Record<string, Object>): NodeInfo {
  const n: NodeInfo = {
    name: recStr(rec, 'name', ''),
    type: recStr(rec, 'type', '')
  };
  n.unavailable = recOptStr(rec, 'unavailable');
  n.dialerProxy = recOptStr(rec, 'dialerProxy');
  const provider = recOptStr(rec, 'provider');
  if (provider !== undefined) {
    n.provider = provider;
  }
  return n;
}

export function parseProxyGroups(value: Object | null): ProxyGroups {
  const rec = asRecord(value);
  if (rec === null) {
    return emptyProxyGroups();
  }
  const groups: GroupInfo[] = [];
  for (const raw of optRecords(rec, 'groups')) {
    groups.push(parseGroupInfo(raw));
  }
  const nodes: NodeInfo[] = [];
  for (const raw of optRecords(rec, 'nodes')) {
    nodes.push(parseNodeInfo(raw));
  }
  return { order: recStrArray(rec, 'order'), groups: groups, nodes: nodes };
}

export function parseProxyDelta(value: Object | null): ProxyDelta {
  const rec = asRecord(value);
  const delta: ProxyDelta = {};
  if (rec === null) {
    return delta;
  }
  if (rec['order'] !== undefined && rec['order'] !== null) {
    delta.order = recStrArray(rec, 'order');
  }
  const groups: GroupInfo[] = [];
  for (const raw of optRecords(rec, 'groups')) {
    groups.push(parseGroupInfo(raw));
  }
  if (groups.length > 0) {
    delta.groups = groups;
  }
  const nodes: NodeInfo[] = [];
  for (const raw of optRecords(rec, 'nodes')) {
    nodes.push(parseNodeInfo(raw));
  }
  if (nodes.length > 0) {
    delta.nodes = nodes;
  }
  if (rec['removed'] !== undefined && rec['removed'] !== null) {
    delta.removed = recStrArray(rec, 'removed');
  }
  return delta;
}

/**
 * Applies a ProxyDelta to the held ProxyGroups state and returns a NEW state.
 * A group or node in the delta replaces the one with the same name; `removed`
 * names are dropped from groups, nodes and order.
 */
export function applyProxyDelta(state: ProxyGroups, delta: ProxyDelta): ProxyGroups {
  let order: string[] = state.order.slice();
  if (delta.order !== undefined) {
    order = delta.order.slice();
  }
  const groups: GroupInfo[] = state.groups.slice();
  if (delta.groups !== undefined) {
    for (const g of delta.groups) {
      const idx = groups.findIndex((it: GroupInfo) => it.name === g.name);
      if (idx >= 0) {
        groups[idx] = g;
      } else {
        groups.push(g);
      }
    }
  }
  const nodes: NodeInfo[] = state.nodes.slice();
  if (delta.nodes !== undefined) {
    for (const n of delta.nodes) {
      const idx = nodes.findIndex((it: NodeInfo) => it.name === n.name);
      if (idx >= 0) {
        nodes[idx] = n;
      } else {
        nodes.push(n);
      }
    }
  }
  if (delta.removed !== undefined && delta.removed.length > 0) {
    const gone = delta.removed;
    order = order.filter((name: string) => gone.indexOf(name) < 0);
    const keptGroups = groups.filter((g: GroupInfo) => gone.indexOf(g.name) < 0);
    const keptNodes = nodes.filter((n: NodeInfo) => gone.indexOf(n.name) < 0);
    groups.length = 0;
    for (const g of keptGroups) {
      groups.push(g);
    }
    nodes.length = 0;
    for (const n of keptNodes) {
      nodes.push(n);
    }
  }
  return { order: order, groups: groups, nodes: nodes };
}

// ---------------------------------------------------------------------------
// UI projection models (what views read). Kept in this pure module so the
// mappers can be unit-checked too; Models.ets re-exports them.
// ---------------------------------------------------------------------------

export interface ProxyNode {
  name: string;
  type: string;
  delay?: number;
  alive?: boolean;
  selected?: boolean;
}

export interface ProxyGroup {
  name: string;
  type: string;
  now?: string;
  nodes: ProxyNode[];
  hidden?: boolean;
  icon?: string;
  testUrl?: string;
  fixed?: string;
  emptyFallback?: string;
}

/** Projects the wire ProxyGroups state into the list of UI groups. */
export function proxyGroupsToUi(state: ProxyGroups): ProxyGroup[] {
  const out: ProxyGroup[] = [];
  const types: Record<string, string> = {};
  for (const n of state.nodes) {
    types[n.name] = n.type;
  }
  for (const g of state.groups) {
    types[g.name] = g.type;
  }
  const byName: Record<string, GroupInfo> = {};
  for (const g of state.groups) {
    byName[g.name] = g;
  }
  const names: string[] = [];
  for (const name of state.order) {
    if (byName[name] !== undefined && names.indexOf(name) < 0) {
      names.push(name);
    }
  }
  for (const g of state.groups) {
    if (names.indexOf(g.name) < 0) {
      names.push(g.name);
    }
  }
  for (const name of names) {
    const g = byName[name];
    const nodes: ProxyNode[] = [];
    if (g.all !== undefined) {
      for (const member of g.all) {
        const t = types[member];
        nodes.push({
          name: member,
          type: t !== undefined ? t : 'Group',
          selected: g.now !== undefined && member === g.now
        });
      }
    }
    const ui: ProxyGroup = {
      name: g.name,
      type: g.type,
      now: g.now,
      nodes: nodes,
      hidden: g.hidden,
      icon: g.icon,
      testUrl: g.testUrl,
      fixed: g.fixed,
      emptyFallback: g.emptyFallback
    };
    out.push(ui);
  }
  return out;
}

// ---------------------------------------------------------------------------
// connection.watch: snapshot ConnectionSnapshot {connections:[ConnectionInfo]};
// event ConnectionDelta {opened?, closed?, counters?, ended?}
// (crates/proto/src/types/live.rs).
// ---------------------------------------------------------------------------

export interface ConnectionFailure {
  kind: string;
  message: string;
}

export interface ConnectionTiming {
  accepted: number;
  dnsStart?: number;
  dnsEnd?: number;
  routed?: number;
  dialStart?: number;
  connected?: number;
  tls?: number;
  dialEnd?: number;
  targetTls?: number;
  decrypted?: number;
}

export interface ConnectionInfo {
  /** u64 kept as a decimal string (no precision loss above 2^53). */
  id: string;
  idNum: number;
  start: number;
  network: string;
  sourceIp: string;
  sourcePort: number;
  destinationIp?: string;
  destinationPort: number;
  host?: string;
  sniffHost?: string;
  inboundType: string;
  inboundIp?: string;
  inboundPort?: number;
  inboundName?: string;
  inboundUser?: string;
  dnsMode?: string;
  uid?: number;
  process?: string;
  processPath?: string;
  remoteDestination?: string;
  sourceGeoIp?: string[];
  destinationGeoIp?: string[];
  sourceAsn?: string;
  destinationAsn?: string;
  rematchName?: string;
  specialRules?: string;
  specialProxy?: string;
  mitm: boolean;
  mitmRefused: boolean;
  chains: string[];
  providerChains?: string[];
  rule: string;
  rulePayload: string;
  ruleIndex?: number;
  upload: number;
  download: number;
  failure?: ConnectionFailure;
  timing?: ConnectionTiming;
  dnsQueries?: string[];
}

export interface ConnectionCounter {
  id: string;
  idNum: number;
  upload: number;
  download: number;
}

export interface ConnectionEnd {
  id: string;
  idNum: number;
  reason: string;
  endedAt: number;
  message: string;
}

export interface ConnectionDelta {
  opened: ConnectionInfo[];
  closed: string[];
  counters: ConnectionCounter[];
  ended: ConnectionEnd[];
}

export interface ConnectionSnapshot {
  connections: ConnectionInfo[];
}

export function parseConnectionInfo(value: Object | null): ConnectionInfo | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const idRaw = recNum(rec, 'id', 0);
  const decryption = asRecord(rec['decryption']);
  const info: ConnectionInfo = {
    id: String(idRaw),
    idNum: idRaw,
    start: recNum(rec, 'start', 0),
    network: recStr(rec, 'network', ''),
    sourceIp: recStr(rec, 'sourceIp', ''),
    sourcePort: recNum(rec, 'sourcePort', 0),
    destinationPort: recNum(rec, 'destinationPort', 0),
    inboundType: recStr(rec, 'inboundType', ''),
    mitm: recBool(rec, 'mitm', false),
    mitmRefused: decryption !== null ? decryption['outcome'] === 'failed' : recBool(rec, 'mitmRefused', false),
    chains: recStrArray(rec, 'chains'),
    rule: recStr(rec, 'rule', ''),
    rulePayload: recStr(rec, 'rulePayload', ''),
    upload: recNum(rec, 'upload', 0),
    download: recNum(rec, 'download', 0)
  };
  const destIp = recOptStr(rec, 'destinationIp');
  if (destIp !== undefined) { info.destinationIp = destIp; }
  const host = recOptStr(rec, 'host');
  if (host !== undefined) { info.host = host; }
  const sniffHost = recOptStr(rec, 'sniffHost');
  if (sniffHost !== undefined) { info.sniffHost = sniffHost; }
  const inboundIp = recOptStr(rec, 'inboundIp');
  if (inboundIp !== undefined) { info.inboundIp = inboundIp; }
  const inboundPort = recOptNum(rec, 'inboundPort');
  if (inboundPort !== undefined) { info.inboundPort = inboundPort; }
  const inboundName = recOptStr(rec, 'inboundName');
  if (inboundName !== undefined) { info.inboundName = inboundName; }
  const inboundUser = recOptStr(rec, 'inboundUser');
  if (inboundUser !== undefined) { info.inboundUser = inboundUser; }
  const dnsMode = recOptStr(rec, 'dnsMode');
  if (dnsMode !== undefined) { info.dnsMode = dnsMode; }
  const uid = recOptNum(rec, 'uid');
  if (uid !== undefined) { info.uid = uid; }
  const process = recOptStr(rec, 'process');
  if (process !== undefined) { info.process = process; }
  const processPath = recOptStr(rec, 'processPath');
  if (processPath !== undefined) { info.processPath = processPath; }
  const remoteDestination = recOptStr(rec, 'remoteDestination');
  if (remoteDestination !== undefined) { info.remoteDestination = remoteDestination; }
  if (rec['sourceGeoIp'] !== undefined && rec['sourceGeoIp'] !== null) {
    info.sourceGeoIp = recStrArray(rec, 'sourceGeoIp');
  }
  if (rec['destinationGeoIp'] !== undefined && rec['destinationGeoIp'] !== null) {
    info.destinationGeoIp = recStrArray(rec, 'destinationGeoIp');
  }
  const sourceAsn = recOptStr(rec, 'sourceAsn');
  if (sourceAsn !== undefined) { info.sourceAsn = sourceAsn; }
  const destinationAsn = recOptStr(rec, 'destinationAsn');
  if (destinationAsn !== undefined) { info.destinationAsn = destinationAsn; }
  const rematchName = recOptStr(rec, 'rematchName');
  if (rematchName !== undefined) { info.rematchName = rematchName; }
  const specialRules = recOptStr(rec, 'specialRules');
  if (specialRules !== undefined) { info.specialRules = specialRules; }
  const specialProxy = recOptStr(rec, 'specialProxy');
  if (specialProxy !== undefined) { info.specialProxy = specialProxy; }
  if (rec['providerChains'] !== undefined && rec['providerChains'] !== null) {
    info.providerChains = recStrArray(rec, 'providerChains');
  }
  const ruleIndex = recOptNum(rec, 'ruleIndex');
  if (ruleIndex !== undefined) { info.ruleIndex = ruleIndex; }
  const failure = asRecord(rec['failure']);
  if (failure !== null) {
    info.failure = {
      kind: recStr(failure, 'kind', ''),
      message: recStr(failure, 'message', '')
    };
  }
  const timingRec = asRecord(rec['timing']);
  if (timingRec !== null) {
    const timing: ConnectionTiming = { accepted: recNum(timingRec, 'accepted', 0) };
    const dnsStart = recOptNum(timingRec, 'dnsStart');
    if (dnsStart !== undefined) { timing.dnsStart = dnsStart; }
    const dnsEnd = recOptNum(timingRec, 'dnsEnd');
    if (dnsEnd !== undefined) { timing.dnsEnd = dnsEnd; }
    const routed = recOptNum(timingRec, 'routed');
    if (routed !== undefined) { timing.routed = routed; }
    const dialStart = recOptNum(timingRec, 'dialStart');
    if (dialStart !== undefined) { timing.dialStart = dialStart; }
    const connected = recOptNum(timingRec, 'connected');
    if (connected !== undefined) { timing.connected = connected; }
    const tls = recOptNum(timingRec, 'tls');
    if (tls !== undefined) { timing.tls = tls; }
    const dialEnd = recOptNum(timingRec, 'dialEnd');
    if (dialEnd !== undefined) { timing.dialEnd = dialEnd; }
    const targetTls = recOptNum(timingRec, 'targetTls');
    if (targetTls !== undefined) { timing.targetTls = targetTls; }
    const decrypted = recOptNum(timingRec, 'decrypted');
    if (decrypted !== undefined) { timing.decrypted = decrypted; }
    info.timing = timing;
  }
  if (rec['dnsQueries'] !== undefined && rec['dnsQueries'] !== null) {
    const ids = recNumArray(rec, 'dnsQueries');
    const strs: string[] = [];
    for (const q of ids) {
      strs.push(String(q));
    }
    info.dnsQueries = strs;
  }
  return info;
}

export function parseConnectionSnapshot(value: Object | null): ConnectionSnapshot {
  const rec = asRecord(value);
  const connections: ConnectionInfo[] = [];
  if (rec !== null) {
    for (const item of optRecords(rec, 'connections')) {
      const info = parseConnectionInfo(item);
      if (info !== null) {
        connections.push(info);
      }
    }
  }
  return { connections: connections };
}

export function emptyConnectionDelta(): ConnectionDelta {
  return { opened: [], closed: [], counters: [], ended: [] };
}

export function parseConnectionDelta(value: Object | null): ConnectionDelta {
  const rec = asRecord(value);
  const delta = emptyConnectionDelta();
  if (rec === null) {
    return delta;
  }
  for (const item of optRecords(rec, 'opened')) {
    const info = parseConnectionInfo(item);
    if (info !== null) {
      delta.opened.push(info);
    }
  }
  for (const id of recNumArray(rec, 'closed')) {
    delta.closed.push(String(id));
  }
  for (const item of optRecords(rec, 'counters')) {
    const idNum = recNum(item, 'id', 0);
    delta.counters.push({
      id: String(idNum),
      idNum: idNum,
      upload: recNum(item, 'upload', 0),
      download: recNum(item, 'download', 0)
    });
  }
  for (const item of optRecords(rec, 'ended')) {
    const idNum = recNum(item, 'id', 0);
    delta.ended.push({
      id: String(idNum),
      idNum: idNum,
      reason: recStr(item, 'reason', ''),
      endedAt: recNum(item, 'endedAt', 0),
      message: recStr(item, 'message', '')
    });
  }
  return delta;
}

/**
 * Applies a ConnectionDelta to a list of ConnectionInfo and returns a new
 * list. Order of application is the contract from live.rs: `opened` first
 * (a repeat replaces), then `counters` and `ended`, then `closed` removes.
 * Newest opens are kept at the front.
 */
export function applyConnectionDelta(current: ConnectionInfo[], delta: ConnectionDelta): ConnectionInfo[] {
  const list: ConnectionInfo[] = current.slice();
  for (const opened of delta.opened) {
    const idx = list.findIndex((it: ConnectionInfo) => it.id === opened.id);
    if (idx >= 0) {
      list[idx] = opened;
    } else {
      list.unshift(opened);
    }
  }
  for (const counter of delta.counters) {
    const idx = list.findIndex((it: ConnectionInfo) => it.id === counter.id);
    if (idx >= 0) {
      // `list` is a fresh array each call and the UI re-projects every change
      // into new ConnectionItem rows, so updating the entry in place is safe.
      const entry = list[idx];
      entry.upload = counter.upload;
      entry.download = counter.download;
    }
  }
  if (delta.closed.length > 0) {
    const closed = delta.closed;
    const kept = list.filter((it: ConnectionInfo) => closed.indexOf(it.id) < 0);
    list.length = 0;
    for (const it of kept) {
      list.push(it);
    }
  }
  return list;
}

/** Legacy UI row shape read by components/ConnectionsView.ets (WS5 replaces it). */
export interface ConnectionItem {
  id: string;
  host: string;
  destinationIP?: string;
  destinationPort: string;
  network: string;
  type: string;
  rule: string;
  rulePayload: string;
  proxyName?: string;
  chains?: string[];
  upload: number;
  download: number;
  start: string;
}

export function toConnectionItem(info: ConnectionInfo): ConnectionItem {
  let host = info.host;
  if (host === undefined || host === '') {
    host = info.sniffHost;
  }
  if (host === undefined || host === '') {
    host = info.destinationIp;
  }
  if (host === undefined || host === '') {
    host = info.remoteDestination;
  }
  if (host === undefined || host === '') {
    host = 'unknown';
  }
  let proxyName: string | undefined = undefined;
  if (info.chains.length > 0) {
    proxyName = info.chains[0];
  }
  const item: ConnectionItem = {
    id: info.id,
    host: host,
    destinationPort: info.destinationPort > 0 ? String(info.destinationPort) : '',
    network: info.network,
    type: info.inboundType,
    rule: info.rule,
    rulePayload: info.rulePayload,
    proxyName: proxyName,
    chains: info.chains,
    upload: info.upload,
    download: info.download,
    start: String(info.start)
  };
  if (info.destinationIp !== undefined) {
    item.destinationIP = info.destinationIp;
  }
  return item;
}

// ---------------------------------------------------------------------------
// traffic.watch: Traffic {up, down, totalUp, totalDown} (bytes/s, counters).
// ---------------------------------------------------------------------------

export interface Traffic {
  up: number;
  down: number;
  totalUp: number;
  totalDown: number;
}

export function parseTraffic(value: Object | null): Traffic {
  const rec = asRecord(value);
  if (rec === null) {
    return { up: 0, down: 0, totalUp: 0, totalDown: 0 };
  }
  return {
    up: recNum(rec, 'up', 0),
    down: recNum(rec, 'down', 0),
    totalUp: recNum(rec, 'totalUp', 0),
    totalDown: recNum(rec, 'totalDown', 0)
  };
}

// ---------------------------------------------------------------------------
// log.watch: LogEntry {level, time, text}; levels: debug|info|warning|error|silent.
// ---------------------------------------------------------------------------

export interface LogEntry {
  level: string;
  time: number;
  text: string;
}

export function parseLogEntry(value: Object | null): LogEntry | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  return {
    level: recStr(rec, 'level', 'info'),
    time: recNum(rec, 'time', 0),
    text: recStr(rec, 'text', '')
  };
}

/** Legacy UI log row (components/LogsView.ets reads `.message`). */
export interface LogItem {
  time: number;
  level: string;
  message: string;
  text: string;
}

export function toLogItem(entry: LogEntry): LogItem {
  return { time: entry.time, level: entry.level, message: entry.text, text: entry.text };
}

// ---------------------------------------------------------------------------
// engine.state stream / snapshot: EngineStatus {state, kind?, faults?}.
// states: created | initialized | configured | running | failed.
// ---------------------------------------------------------------------------

export interface ServiceFault {
  service: string;
  name: string;
  address: string;
  reason: string;
  message: string;
}

export interface EngineStatus {
  state: string;
  kind?: string;
  faults: ServiceFault[];
}

export function emptyEngineStatus(): EngineStatus {
  return { state: 'created', faults: [] };
}

export function isEngineRunning(status: EngineStatus | null): boolean {
  return status !== null && status.state === 'running';
}

export function parseEngineStatus(value: Object | null): EngineStatus | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const status: EngineStatus = {
    state: recStr(rec, 'state', 'created'),
    faults: []
  };
  const kind = recOptStr(rec, 'kind');
  if (kind !== undefined) {
    status.kind = kind;
  }
  for (const raw of optRecords(rec, 'faults')) {
    status.faults.push({
      service: recStr(raw, 'service', ''),
      name: recStr(raw, 'name', ''),
      address: recStr(raw, 'address', ''),
      reason: recStr(raw, 'reason', ''),
      message: recStr(raw, 'message', '')
    });
  }
  return status;
}

// ---------------------------------------------------------------------------
// core.stats: CoreStats {rss, process?, geo?, mitm?, scripts?, connections?,
// dns?, rules?, sharedIdleBytes?, tailscale?, tun?, runtime?}.
// rss and every *Bytes value are bytes. `connections` is an OBJECT
// (ConnectionStats), not a count — use `.connections.open`.
// ---------------------------------------------------------------------------

export interface Budget {
  used: number;
  limit: number;
}

export interface ProcessStats {
  rssAnonBytes?: number;
  rssFileBytes?: number;
  rssShmemBytes?: number;
  physicalFootprintBytes?: number;
  privateCommitBytes?: number;
  nativeHeapInUseBytes?: number;
  nativeHeapReservedBytes?: number;
}

export interface GeoStats {
  ipSourceBytes?: number;
  asnSourceBytes?: number;
  siteEstimatedBytes?: number;
  siteCount?: number;
}

export interface MitmStats {
  /** concord schema: `capture_bytes: Option<Budget>` (crates/proto/src/types/stats.rs). */
  captureBytes?: Budget;
  /** concord schema: `body_bytes: Option<Budget>`. */
  bodyBytes?: Budget;
  cachedLeafCount?: number;
  cachedLeafDerBytes?: number;
}

export interface ScriptStats {
  quickJsSlots?: Budget;
  quickJsBytes?: Budget;
  jqSlots?: Budget;
  jqTreeBytes?: Budget;
}

export interface ConnectionStats {
  open: number;
  udpFlows: number;
  natSlots: number;
  recordEstimatedBytes?: number;
  udpStateEstimatedBytes?: number;
}

export interface DnsStats {
  mainCache?: Budget;
  cacheEntries?: number;
  cacheStorageEstimatedBytes?: number;
  fakeIpV4?: Budget;
  fakeIpV6?: Budget;
  fakeIpStorageEstimatedBytes?: number;
}

export interface RuleStats {
  mainTableBytes: number;
  mainCount?: number;
  programEstimatedBytes?: number;
  providerEstimatedBytes?: number;
  providerCount?: number;
}

export interface TailscaleStats {
  goBytes: number;
}

export interface TunStats {
  rxPackets: number;
  rxDropped: number;
  txErrors: number;
  tcpAccepted: number;
  tcpRefused: number;
  tcpActive: number;
  udpPackets: number;
  udpReplies: number;
  udpOversize: number;
  udpSessions: number;
  dnsHijacked: number;
  icmpEcho: number;
}

export interface RuntimeStats {
  workers: number;
  aliveTasks: number;
  globalQueueDepth: number;
}

export interface CoreStats {
  rss: number;
  process?: ProcessStats;
  geo?: GeoStats;
  mitm?: MitmStats;
  scripts?: ScriptStats;
  connections?: ConnectionStats;
  dns?: DnsStats;
  rules?: RuleStats;
  sharedIdleBytes?: number;
  tailscale?: TailscaleStats;
  tun?: TunStats;
  runtime?: RuntimeStats;
  /** @deprecated legacy alias of `rss` kept for components/DashboardView.ets (WS6 replaces it). */
  memoryBytes?: number;
  /** @deprecated not part of concord CoreStats; always undefined. */
  uptimeMs?: number;
}

function parseBudget(value: Object | null): Budget | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  return { used: recNum(rec, 'used', 0), limit: recNum(rec, 'limit', 0) };
}

export function parseCoreStats(value: Object | null): CoreStats {
  const rec = asRecord(value);
  if (rec === null) {
    return { rss: 0 };
  }
  const stats: CoreStats = { rss: recNum(rec, 'rss', 0) };
  stats.memoryBytes = stats.rss;
  const proc = asRecord(rec['process']);
  if (proc !== null) {
    const p: ProcessStats = {};
    const rssAnon = recOptNum(proc, 'rssAnonBytes');
    if (rssAnon !== undefined) { p.rssAnonBytes = rssAnon; }
    const rssFile = recOptNum(proc, 'rssFileBytes');
    if (rssFile !== undefined) { p.rssFileBytes = rssFile; }
    const rssShmem = recOptNum(proc, 'rssShmemBytes');
    if (rssShmem !== undefined) { p.rssShmemBytes = rssShmem; }
    const footprint = recOptNum(proc, 'physicalFootprintBytes');
    if (footprint !== undefined) { p.physicalFootprintBytes = footprint; }
    const priv = recOptNum(proc, 'privateCommitBytes');
    if (priv !== undefined) { p.privateCommitBytes = priv; }
    const heapInUse = recOptNum(proc, 'nativeHeapInUseBytes');
    if (heapInUse !== undefined) { p.nativeHeapInUseBytes = heapInUse; }
    const heapReserved = recOptNum(proc, 'nativeHeapReservedBytes');
    if (heapReserved !== undefined) { p.nativeHeapReservedBytes = heapReserved; }
    stats.process = p;
  }
  const geo = asRecord(rec['geo']);
  if (geo !== null) {
    const g: GeoStats = {};
    const ip = recOptNum(geo, 'ipSourceBytes');
    if (ip !== undefined) { g.ipSourceBytes = ip; }
    const asn = recOptNum(geo, 'asnSourceBytes');
    if (asn !== undefined) { g.asnSourceBytes = asn; }
    const site = recOptNum(geo, 'siteEstimatedBytes');
    if (site !== undefined) { g.siteEstimatedBytes = site; }
    const count = recOptNum(geo, 'siteCount');
    if (count !== undefined) { g.siteCount = count; }
    stats.geo = g;
  }
  const mitm = asRecord(rec['mitm']);
  if (mitm !== null) {
    const m: MitmStats = {};
    const capture = parseBudget(mitm['captureBytes']);
    if (capture !== null) { m.captureBytes = capture; }
    const body = parseBudget(mitm['bodyBytes']);
    if (body !== null) { m.bodyBytes = body; }
    const leaves = recOptNum(mitm, 'cachedLeafCount');
    if (leaves !== undefined) { m.cachedLeafCount = leaves; }
    const der = recOptNum(mitm, 'cachedLeafDerBytes');
    if (der !== undefined) { m.cachedLeafDerBytes = der; }
    stats.mitm = m;
  }
  const scripts = asRecord(rec['scripts']);
  if (scripts !== null) {
    const s: ScriptStats = {};
    const qslots = parseBudget(scripts['quickJsSlots']);
    if (qslots !== null) { s.quickJsSlots = qslots; }
    const qbytes = parseBudget(scripts['quickJsBytes']);
    if (qbytes !== null) { s.quickJsBytes = qbytes; }
    const jslots = parseBudget(scripts['jqSlots']);
    if (jslots !== null) { s.jqSlots = jslots; }
    const jbytes = parseBudget(scripts['jqTreeBytes']);
    if (jbytes !== null) { s.jqTreeBytes = jbytes; }
    stats.scripts = s;
  }
  const conns = asRecord(rec['connections']);
  if (conns !== null) {
    const c: ConnectionStats = {
      open: recNum(conns, 'open', 0),
      udpFlows: recNum(conns, 'udpFlows', 0),
      natSlots: recNum(conns, 'natSlots', 0)
    };
    const recBytes = recOptNum(conns, 'recordEstimatedBytes');
    if (recBytes !== undefined) { c.recordEstimatedBytes = recBytes; }
    const udpBytes = recOptNum(conns, 'udpStateEstimatedBytes');
    if (udpBytes !== undefined) { c.udpStateEstimatedBytes = udpBytes; }
    stats.connections = c;
  }
  const dns = asRecord(rec['dns']);
  if (dns !== null) {
    const d: DnsStats = {};
    const main = parseBudget(dns['mainCache']);
    if (main !== null) { d.mainCache = main; }
    const entries = recOptNum(dns, 'cacheEntries');
    if (entries !== undefined) { d.cacheEntries = entries; }
    const storage = recOptNum(dns, 'cacheStorageEstimatedBytes');
    if (storage !== undefined) { d.cacheStorageEstimatedBytes = storage; }
    const v4 = parseBudget(dns['fakeIpV4']);
    if (v4 !== null) { d.fakeIpV4 = v4; }
    const v6 = parseBudget(dns['fakeIpV6']);
    if (v6 !== null) { d.fakeIpV6 = v6; }
    const fakeStorage = recOptNum(dns, 'fakeIpStorageEstimatedBytes');
    if (fakeStorage !== undefined) { d.fakeIpStorageEstimatedBytes = fakeStorage; }
    stats.dns = d;
  }
  const rules = asRecord(rec['rules']);
  if (rules !== null) {
    const r: RuleStats = { mainTableBytes: recNum(rules, 'mainTableBytes', 0) };
    const mainCount = recOptNum(rules, 'mainCount');
    if (mainCount !== undefined) { r.mainCount = mainCount; }
    const prog = recOptNum(rules, 'programEstimatedBytes');
    if (prog !== undefined) { r.programEstimatedBytes = prog; }
    const provBytes = recOptNum(rules, 'providerEstimatedBytes');
    if (provBytes !== undefined) { r.providerEstimatedBytes = provBytes; }
    const provCount = recOptNum(rules, 'providerCount');
    if (provCount !== undefined) { r.providerCount = provCount; }
    stats.rules = r;
  }
  const sharedIdle = recOptNum(rec, 'sharedIdleBytes');
  if (sharedIdle !== undefined) { stats.sharedIdleBytes = sharedIdle; }
  const tailscale = asRecord(rec['tailscale']);
  if (tailscale !== null) {
    stats.tailscale = { goBytes: recNum(tailscale, 'goBytes', 0) };
  }
  const tun = asRecord(rec['tun']);
  if (tun !== null) {
    stats.tun = {
      rxPackets: recNum(tun, 'rxPackets', 0),
      rxDropped: recNum(tun, 'rxDropped', 0),
      txErrors: recNum(tun, 'txErrors', 0),
      tcpAccepted: recNum(tun, 'tcpAccepted', 0),
      tcpRefused: recNum(tun, 'tcpRefused', 0),
      tcpActive: recNum(tun, 'tcpActive', 0),
      udpPackets: recNum(tun, 'udpPackets', 0),
      udpReplies: recNum(tun, 'udpReplies', 0),
      udpOversize: recNum(tun, 'udpOversize', 0),
      udpSessions: recNum(tun, 'udpSessions', 0),
      dnsHijacked: recNum(tun, 'dnsHijacked', 0),
      icmpEcho: recNum(tun, 'icmpEcho', 0)
    };
  }
  const runtime = asRecord(rec['runtime']);
  if (runtime !== null) {
    stats.runtime = {
      workers: recNum(runtime, 'workers', 0),
      aliveTasks: recNum(runtime, 'aliveTasks', 0),
      globalQueueDepth: recNum(runtime, 'globalQueueDepth', 0)
    };
  }
  return stats;
}

// ---------------------------------------------------------------------------
// config.general: GeneralState (crates/proto/src/types/state.rs).
// ---------------------------------------------------------------------------

export interface TunState {
  enable: boolean;
  device: string;
  autoRoute: boolean;
  autoDetectInterface: boolean;
  dnsHijack: string[];
  mtu: number;
}

export interface GeneralState {
  seq: number;
  port: number;
  socksPort: number;
  redirPort: number;
  tproxyPort: number;
  mixedPort: number;
  allowLan: boolean;
  bindAddress: string;
  lanAllowedIps: string[];
  lanDisallowedIps: string[];
  authentication: string[];
  skipAuthPrefixes: string[];
  mode: string;
  logLevel: string;
  ipv6: boolean;
  tcpConcurrent: boolean;
  unifiedDelay: boolean;
  findProcessMode: string;
  interfaceName: string;
  routingMark: number;
  sniffing: boolean;
  globalUa: string;
  keepAliveIdle: number;
  keepAliveInterval: number;
  disableKeepAlive: boolean;
  geoAutoUpdate: boolean;
  geoUpdateInterval: number;
  geoxUrl: Record<string, string>;
  tun: TunState;
  selections: Record<string, string>;
  fellBack: boolean;
  /** Raw JSON text of the last config.general result (diagnostics). */
  raw: string;
}

export function parseGeneralState(value: Object | null): GeneralState | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const tunRec = asRecord(rec['tun']);
  const tun: TunState = {
    enable: tunRec !== null ? recBool(tunRec, 'enable', false) : false,
    device: tunRec !== null ? recStr(tunRec, 'device', '') : '',
    autoRoute: tunRec !== null ? recBool(tunRec, 'autoRoute', false) : false,
    autoDetectInterface: tunRec !== null ? recBool(tunRec, 'autoDetectInterface', false) : false,
    dnsHijack: tunRec !== null ? recStrArray(tunRec, 'dnsHijack') : [],
    mtu: tunRec !== null ? recNum(tunRec, 'mtu', 0) : 0
  };
  return {
    seq: recNum(rec, 'seq', 0),
    port: recNum(rec, 'port', 0),
    socksPort: recNum(rec, 'socksPort', 0),
    redirPort: recNum(rec, 'redirPort', 0),
    tproxyPort: recNum(rec, 'tproxyPort', 0),
    mixedPort: recNum(rec, 'mixedPort', 0),
    allowLan: recBool(rec, 'allowLan', false),
    bindAddress: recStr(rec, 'bindAddress', ''),
    lanAllowedIps: recStrArray(rec, 'lanAllowedIps'),
    lanDisallowedIps: recStrArray(rec, 'lanDisallowedIps'),
    authentication: recStrArray(rec, 'authentication'),
    skipAuthPrefixes: recStrArray(rec, 'skipAuthPrefixes'),
    mode: recStr(rec, 'mode', ''),
    logLevel: recStr(rec, 'logLevel', ''),
    ipv6: recBool(rec, 'ipv6', false),
    tcpConcurrent: recBool(rec, 'tcpConcurrent', false),
    unifiedDelay: recBool(rec, 'unifiedDelay', false),
    findProcessMode: recStr(rec, 'findProcessMode', ''),
    interfaceName: recStr(rec, 'interfaceName', ''),
    routingMark: recNum(rec, 'routingMark', 0),
    sniffing: recBool(rec, 'sniffing', false),
    globalUa: recStr(rec, 'globalUa', ''),
    keepAliveIdle: recNum(rec, 'keepAliveIdle', 0),
    keepAliveInterval: recNum(rec, 'keepAliveInterval', 0),
    disableKeepAlive: recBool(rec, 'disableKeepAlive', false),
    geoAutoUpdate: recBool(rec, 'geoAutoUpdate', false),
    geoUpdateInterval: recNum(rec, 'geoUpdateInterval', 0),
    geoxUrl: recStrMap(rec, 'geoxUrl'),
    tun: tun,
    selections: recStrMap(rec, 'selections'),
    fellBack: recBool(rec, 'fellBack', false),
    raw: JSON.stringify(rec)
  };
}

// ---------------------------------------------------------------------------
// rule.list: RuleList {rules: [RuleEntry {type, payload, target}]}.
// ---------------------------------------------------------------------------

export interface RuleEntry {
  type: string;
  payload: string;
  target: string;
}

export function parseRuleList(value: Object | null): RuleEntry[] {
  const out: RuleEntry[] = [];
  const rec = asRecord(value);
  if (rec === null) {
    return out;
  }
  for (const raw of optRecords(rec, 'rules')) {
    out.push({
      type: recStr(raw, 'type', ''),
      payload: recStr(raw, 'payload', ''),
      target: recStr(raw, 'target', '')
    });
  }
  return out;
}

/** Flat UI rule row (index/type/payload/proxy; resolves a connection's rule). */
export interface RuleItem {
  index: number;
  type: string;
  payload: string;
  proxy: string;
}

export function toRuleItems(rules: RuleEntry[]): RuleItem[] {
  const out: RuleItem[] = [];
  let index = 0;
  for (const r of rules) {
    out.push({ index: index, type: r.type, payload: r.payload, proxy: r.target });
    index++;
  }
  return out;
}

// ---------------------------------------------------------------------------
// Other stream payloads dispatched by the core session (WS5 / WS6 / WS8 use them).
// ---------------------------------------------------------------------------

export interface DnsEntry {
  timedOut?: boolean;
  id: number;
  domain: string;
  type: string;
  initiator: string;
  upstream: string;
  cached: boolean;
  answers: string[];
  rcode: string;
  error: string;
  delay: number;
  time: number;
}

export function parseDnsEntry(value: Object | null): DnsEntry | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  return {
    id: recNum(rec, 'id', 0),
    domain: recStr(rec, 'domain', ''),
    type: recStr(rec, 'type', ''),
    initiator: recStr(rec, 'initiator', ''),
    upstream: recStr(rec, 'upstream', ''),
    cached: recBool(rec, 'cached', false),
    answers: recStrArray(rec, 'answers'),
    rcode: recStr(rec, 'rcode', ''),
    error: recStr(rec, 'error', ''),
    timedOut: rec['timedOut'] === true,
    delay: recNum(rec, 'delay', 0),
    time: recNum(rec, 'time', 0)
  };
}

export interface RouteStamp {
  epoch: number;
  version: number;
  running: boolean;
}

export function parseRouteStamp(value: Object | null): RouteStamp | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  return {
    epoch: recNum(rec, 'epoch', 0),
    version: recNum(rec, 'version', 0),
    running: recBool(rec, 'running', false)
  };
}

export interface MeshLogin {
  state: string;
  url?: string;
  error?: string;
}

export interface MeshStatus {
  network: string;
  state: string;
  login: MeshLogin;
  error?: string;
  name: string;
  own: Object | null;
  exitNode: string;
  peers: Object[];
}

export function parseMeshStatus(value: Object | null): MeshStatus | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const loginRec = asRecord(rec['login']);
  const login: MeshLogin = { state: loginRec !== null ? recStr(loginRec, 'state', '') : '' };
  if (loginRec !== null) {
    const url = recOptStr(loginRec, 'url');
    if (url !== undefined) { login.url = url; }
    const error = recOptStr(loginRec, 'error');
    if (error !== undefined) { login.error = error; }
  }
  const status: MeshStatus = {
    network: recStr(rec, 'network', ''),
    state: recStr(rec, 'state', ''),
    login: login,
    name: recStr(rec, 'name', ''),
    own: rec['own'] !== undefined && rec['own'] !== null ? rec['own'] as Object : null,
    exitNode: recStr(rec, 'exitNode', ''),
    peers: asObjectArray(rec['peers'])
  };
  const err = recOptStr(rec, 'error');
  if (err !== undefined) {
    status.error = err;
  }
  return status;
}

export interface CoreEvent {
  type: string;
  kind: string;
  name: string;
  phase: string;
  error: string;
  url: string;
  value: number;
  title: string;
  subtitle: string;
  body: string;
  script: string;
  seq: number;
  origin: string;
  /** Raw event object for the parts not surfaced above. */
  raw: Object;
}

export function parseCoreEvent(value: Object | null): CoreEvent | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  return {
    type: recStr(rec, 'type', ''),
    kind: recStr(rec, 'kind', ''),
    name: recStr(rec, 'name', ''),
    phase: recStr(rec, 'phase', ''),
    error: recStr(rec, 'error', ''),
    url: recStr(rec, 'url', ''),
    value: recNum(rec, 'value', 0),
    title: recStr(rec, 'title', ''),
    subtitle: recStr(rec, 'subtitle', ''),
    body: recStr(rec, 'body', ''),
    script: recStr(rec, 'script', ''),
    seq: recNum(rec, 'seq', 0),
    origin: recStr(rec, 'origin', ''),
    raw: rec
  };
}

export interface DelayResult {
  name: string;
  url: string;
  /** ms when positive, -1 timeout, -2 failure. */
  value: number;
}

export function parseDelayResult(value: Object | null): DelayResult | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  return {
    name: recStr(rec, 'name', ''),
    url: recStr(rec, 'url', ''),
    value: recNum(rec, 'value', -2)
  };
}

export interface DelayRunEvent {
  type: string;
  name: string;
  url: string;
  value: number;
}

export function parseDelayRunEvent(value: Object | null): DelayRunEvent | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  return {
    type: recStr(rec, 'type', ''),
    name: recStr(rec, 'name', ''),
    url: recStr(rec, 'url', ''),
    value: recNum(rec, 'value', 0)
  };
}

/** Warning.subject (concord proto `WarningSubject`): the node or listener it is about. */
export interface WarningSubject {
  /** `node` or `listener`. */
  kind: string;
  name: string;
}

export interface WarningInfo {
  level: string;
  code: string;
  path: string;
  message: string;
  key: string;
  /** Node/listener the warning is about, or null when the schema omits it. */
  subject: WarningSubject | null;
}

/** Warning.subject: `{kind, name}` or null (never a stringified object). */
export function parseWarningSubject(value: Object | null | undefined): WarningSubject | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  return {
    kind: recStr(rec, 'kind', ''),
    name: recStr(rec, 'name', '')
  };
}

export function parseWarnings(value: Object | null): WarningInfo[] {
  const out: WarningInfo[] = [];
  const rec = asRecord(value);
  if (rec === null) {
    return out;
  }
  for (const raw of optRecords(rec, 'warnings')) {
    out.push({
      level: recStr(raw, 'level', ''),
      code: recStr(raw, 'code', ''),
      path: recStr(raw, 'path', ''),
      message: recStr(raw, 'message', ''),
      key: recStr(raw, 'key', ''),
      subject: parseWarningSubject(raw['subject'])
    });
  }
  return out;
}

export interface ProxyState {
  name: string;
  udp: boolean;
  alive: boolean;
  history: DelayRecord[];
}

export interface DelayRecord {
  time: number;
  delay: number;
}

/** proxy.states result: {proxies:[ProxyState{name,udp,alive,history,extra}]}. */
export function parseProxyStates(value: Object | null): ProxyState[] {
  const out: ProxyState[] = [];
  const rec = asRecord(value);
  if (rec === null) {
    return out;
  }
  for (const raw of optRecords(rec, 'proxies')) {
    const history: DelayRecord[] = [];
    for (const h of optRecords(raw, 'history')) {
      history.push({ time: recNum(h, 'time', 0), delay: recNum(h, 'delay', 0) });
    }
    out.push({
      name: recStr(raw, 'name', ''),
      udp: recBool(raw, 'udp', false),
      alive: recBool(raw, 'alive', false),
      history: history
    });
  }
  return out;
}
