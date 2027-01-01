/**
 * WS5 Requests models + pure helpers (no HarmonyOS kit imports, no globals).
 *
 * Wire DTOs mirror concord @ c6d556a schema/api.json:
 *   mitm.query      → MitmQueryAnswer {capturing, since, version, oldest, held, matched, exchanges, next?, unmatched?, facets?, rate?, median-duration?}
 *   mitm.exchange   → MitmExchangeResult {result: MitmExchange | null}
 *   mitm.exchanges  → MitmExchangesResult {result: {capturing, since?, exchanges, closed}}
 *   mitm.body       → MitmBodyResult {result: {data(base64), truncated?, encoding?} | null}
 *   dns.query       → DnsQueryResult {rcode(int), questions, answers, authorities, additionals, ...}
 *
 * Connection helpers build on ConnectionInfo / ConnectionDelta from CoreModels:
 * the Requests view keeps a run log of every connection (open or closed),
 * with status filter, search, facets (host/process/rule/chain) and sort.
 */
import {
  ConnectionDelta,
  ConnectionInfo,
  ConnectionSnapshot,
  DnsEntry,
  asObjectArray,
  asRecord,
  recBool,
  recNum,
  recOptNum,
  recOptStr,
  recStr
} from './CoreModels';

// ---------------------------------------------------------------------------
// Connection run log (newer FlClash requests log all connections of the run).
// ---------------------------------------------------------------------------

export interface ConnRecord {
  info: ConnectionInfo;
  /** 'active' | 'closed' */
  status: string;
  /** Unix ms when ended (0 while active). */
  closedAt: number;
  /** ConnectionEndReason: local | remote | finished | timeout | reset | core | error | failed ('' while active). */
  endReason: string;
  endMessage: string;
}

export const MAX_CONN_RECORDS: number = 1000;

export function newConnRecord(info: ConnectionInfo): ConnRecord {
  return { info: info, status: 'active', closedAt: 0, endReason: '', endMessage: '' };
}

/** Host shown for a connection: host → sniffHost → destinationIp → remoteDestination. */
export function connHost(info: ConnectionInfo): string {
  if (info.host !== undefined && info.host !== '') {
    return info.host;
  }
  if (info.sniffHost !== undefined && info.sniffHost !== '') {
    return info.sniffHost;
  }
  if (info.destinationIp !== undefined && info.destinationIp !== '') {
    return info.destinationIp;
  }
  if (info.remoteDestination !== undefined && info.remoteDestination !== '') {
    return info.remoteDestination;
  }
  return 'unknown';
}

export function connIsFailed(rec: ConnRecord): boolean {
  return rec.info.failure !== undefined || rec.endReason === 'failed';
}

export function connLastChain(info: ConnectionInfo): string {
  if (info.chains.length === 0) {
    return '';
  }
  return info.chains[info.chains.length - 1];
}

/** End reason → l10n key (services/l10n/Keys.ets); '' for unknown. */
export function connEndReasonKey(reason: string): string {
  if (reason === 'local') {
    return 'connectionEndLocal';
  }
  if (reason === 'remote') {
    return 'connectionEndRemote';
  }
  if (reason === 'finished') {
    return 'connectionEndFinished';
  }
  if (reason === 'core') {
    return 'connectionEndCore';
  }
  if (reason === 'reset') {
    return 'connectionEndReset';
  }
  if (reason === 'timeout') {
    return 'timeout';
  }
  if (reason === 'failed') {
    return 'connectionsFailed';
  }
  if (reason === 'error') {
    return 'error';
  }
  return '';
}

/** Snapshot replaces the active part of the run log; records not in it become closed. */
export function applyConnSnapshot(records: ConnRecord[], snapshot: ConnectionSnapshot): ConnRecord[] {
  const present: string[] = [];
  const out: ConnRecord[] = [];
  for (const info of snapshot.connections) {
    present.push(info.id);
    out.push(newConnRecord(info));
  }
  out.sort((a: ConnRecord, b: ConnRecord) => b.info.start - a.info.start);
  for (const rec of records) {
    if (present.indexOf(rec.info.id) < 0) {
      const ended: ConnRecord = {
        info: rec.info,
        status: 'closed',
        closedAt: rec.closedAt > 0 ? rec.closedAt : 0,
        endReason: rec.endReason,
        endMessage: rec.endMessage
      };
      out.push(ended);
    }
  }
  if (out.length > MAX_CONN_RECORDS) {
    out.length = MAX_CONN_RECORDS;
  }
  return out;
}

/**
 * Applies a ConnectionDelta to the run log. Order from live.rs: opened (a
 * repeat replaces) → counters / ended → closed (record becomes 'closed',
 * newest-first order is kept: opened records go in front).
 */
export function applyConnDelta(records: ConnRecord[], delta: ConnectionDelta): ConnRecord[] {
  const list: ConnRecord[] = records.slice();
  for (const opened of delta.opened) {
    const idx = list.findIndex((r: ConnRecord) => r.info.id === opened.id);
    if (idx >= 0) {
      list[idx] = newConnRecord(opened);
    } else {
      list.unshift(newConnRecord(opened));
    }
  }
  for (const counter of delta.counters) {
    const idx = list.findIndex((r: ConnRecord) => r.info.id === counter.id);
    if (idx >= 0) {
      const info = list[idx].info;
      info.upload = counter.upload;
      info.download = counter.download;
    }
  }
  for (const end of delta.ended) {
    const idx = list.findIndex((r: ConnRecord) => r.info.id === end.id);
    if (idx >= 0) {
      const rec = list[idx];
      list[idx] = {
        info: rec.info,
        status: rec.status,
        closedAt: end.endedAt,
        endReason: end.reason,
        endMessage: end.message
      };
    }
  }
  for (const id of delta.closed) {
    const idx = list.findIndex((r: ConnRecord) => r.info.id === id);
    if (idx >= 0) {
      const rec = list[idx];
      list[idx] = {
        info: rec.info,
        status: 'closed',
        closedAt: rec.closedAt,
        endReason: rec.endReason,
        endMessage: rec.endMessage
      };
    }
  }
  return list;
}

// ---------------------------------------------------------------------------
// Connection filter / sort (client-side; FlClash connection_filter*.dart).
// ---------------------------------------------------------------------------

/**
 * One condition row, mirroring FlClash `RecordCondition<TrackerInfo>`
 * (connection_query.dart): a field, a match (contains / equals), whether it
 * excludes, plus a regex op.
 */
export interface ConnCondition {
  /** host | app | exit | rule | net | ip | state */
  field: string;
  /** contains | equals | not_contains | not_equals | regex */
  op: string;
  value: string;
}

export interface ConnFilter {
  /** all | active | closed | failed */
  status: string;
  /** Free text (host, process, rule, chain, ip, port, rule payload). */
  query: string;
  /** time_desc | time_asc | upload_desc | download_desc | host_asc | rule_asc | duration_desc */
  sort: string;
  /** '' = any. Facet values picked from the list. */
  host: string;
  process: string;
  rule: string;
  chain: string;
  /**
   * Condition rows (FlClash conditionsMatcher): rows on the same field widen
   * each other (OR), rows on different fields narrow (AND), a negated op
   * (not_contains / not_equals) drops whatever it holds.
   */
  conditions: ConnCondition[];
}

/** A named, saved connection filter (conditions + facets + status + query). */
export interface ConnFilterPreset {
  name: string;
  filter: ConnFilter;
}

export const CONN_CONDITION_FIELDS: string[] = ['host', 'app', 'exit', 'rule', 'net', 'ip', 'state'];
export const CONN_CONDITION_OPS: string[] = ['contains', 'equals', 'not_contains', 'not_equals', 'regex'];
export const MAX_CONN_PRESETS: number = 24;

export function emptyConnFilter(): ConnFilter {
  return {
    status: 'all', query: '', sort: 'time_desc', host: '', process: '', rule: '', chain: '', conditions: []
  };
}

export function connFilterActive(f: ConnFilter): boolean {
  return f.status !== 'all' || f.query !== '' || f.host !== '' || f.process !== '' || f.rule !== '' ||
    f.chain !== '' || f.conditions.length > 0;
}

/** Deep copy of a filter (conditions array included). */
export function cloneConnFilter(f: ConnFilter): ConnFilter {
  const conds: ConnCondition[] = [];
  for (const c of f.conditions) {
    conds.push({ field: c.field, op: c.op, value: c.value });
  }
  return {
    status: f.status, query: f.query, sort: f.sort, host: f.host, process: f.process, rule: f.rule,
    chain: f.chain, conditions: conds
  };
}

/** Values of a record a condition field reads (FlClash ConnectionField.valuesOf). */
export function connFieldValues(rec: ConnRecord, field: string): string[] {
  const info = rec.info;
  if (field === 'host') {
    return [
      connHost(info),
      info.sniffHost !== undefined ? info.sniffHost : '',
      info.host !== undefined ? info.host : ''
    ];
  }
  if (field === 'app' || field === 'process') {
    return [info.process !== undefined ? info.process : '', info.processPath !== undefined ? info.processPath : ''];
  }
  if (field === 'exit' || field === 'chain') {
    return info.chains.slice();
  }
  if (field === 'rule') {
    return [info.rule, info.rulePayload];
  }
  if (field === 'net' || field === 'network') {
    return [info.network, info.inboundType];
  }
  if (field === 'ip') {
    return [
      info.destinationIp !== undefined ? info.destinationIp : '',
      info.sourceIp !== undefined ? info.sourceIp : '',
      info.remoteDestination !== undefined ? info.remoteDestination : ''
    ];
  }
  if (field === 'state' || field === 'status') {
    return connIsFailed(rec) ? [rec.status, 'failed'] : [rec.status];
  }
  return [];
}

export function connConditionExcludes(op: string): boolean {
  return op === 'not_contains' || op === 'not_equals';
}

export function connConditionActive(c: ConnCondition): boolean {
  return c.field !== '' && c.value.trim() !== '';
}

/** Positive match of one condition on a record (negation is handled by the caller). */
export function connConditionHolds(rec: ConnRecord, c: ConnCondition): boolean {
  const raw = c.value.trim();
  if (raw === '') {
    return false;
  }
  const values = connFieldValues(rec, c.field);
  let op = c.op;
  if (op === 'not_contains') {
    op = 'contains';
  } else if (op === 'not_equals') {
    op = 'equals';
  }
  if (op === 'regex') {
    try {
      const re = new RegExp(raw, 'i');
      for (const v of values) {
        if (re.test(v)) {
          return true;
        }
      }
    } catch (err) {
      return false;
    }
    return false;
  }
  const needle = raw.toLowerCase();
  for (const v of values) {
    const lv = v.toLowerCase();
    if (op === 'equals') {
      if (lv === needle) {
        return true;
      }
    } else if (lv.indexOf(needle) >= 0) {
      return true;
    }
  }
  return false;
}

/**
 * FlClash conditionsMatcher: excluding conditions drop what they hold; the
 * rest are grouped by field — one row holds when any of its conditions holds,
 * every row must hold.
 */
export function connConditionsPass(rec: ConnRecord, conditions: ConnCondition[]): boolean {
  const fields: string[] = [];
  const rows: boolean[][] = [];
  for (const c of conditions) {
    if (!connConditionActive(c)) {
      continue;
    }
    const holds = connConditionHolds(rec, c);
    if (connConditionExcludes(c.op)) {
      if (holds) {
        return false;
      }
      continue;
    }
    const at = fields.indexOf(c.field);
    if (at < 0) {
      fields.push(c.field);
      rows.push([holds]);
    } else {
      rows[at].push(holds);
    }
  }
  for (const row of rows) {
    let any = false;
    for (const h of row) {
      if (h) {
        any = true;
        break;
      }
    }
    if (!any) {
      return false;
    }
  }
  return true;
}

export function connMatchesQuery(rec: ConnRecord, query: string): boolean {
  const q = query.trim().toLowerCase();
  if (q === '') {
    return true;
  }
  const info = rec.info;
  const hay: string[] = [
    connHost(info),
    info.sniffHost !== undefined ? info.sniffHost : '',
    info.destinationIp !== undefined ? info.destinationIp : '',
    String(info.destinationPort),
    info.network,
    info.inboundType,
    info.process !== undefined ? info.process : '',
    info.rule,
    info.rulePayload,
    info.chains.join(' '),
    info.remoteDestination !== undefined ? info.remoteDestination : '',
    info.destinationAsn !== undefined ? info.destinationAsn : ''
  ];
  if (info.sourceGeoIp !== undefined) {
    hay.push(info.sourceGeoIp.join(' '));
  }
  if (info.destinationGeoIp !== undefined) {
    hay.push(info.destinationGeoIp.join(' '));
  }
  return hay.join('\n').toLowerCase().indexOf(q) >= 0;
}

export function connMatches(rec: ConnRecord, f: ConnFilter): boolean {
  if (f.status === 'active' && rec.status !== 'active') {
    return false;
  }
  if (f.status === 'closed' && rec.status !== 'closed') {
    return false;
  }
  if (f.status === 'failed' && !connIsFailed(rec)) {
    return false;
  }
  if (f.host !== '' && connHost(rec.info) !== f.host) {
    return false;
  }
  if (f.process !== '') {
    const p = rec.info.process !== undefined ? rec.info.process : '';
    if (p !== f.process) {
      return false;
    }
  }
  if (f.rule !== '' && rec.info.rule !== f.rule) {
    return false;
  }
  if (f.chain !== '') {
    const last = connLastChain(rec.info);
    if (last !== f.chain && rec.info.chains.indexOf(f.chain) < 0) {
      return false;
    }
  }
  if (f.conditions.length > 0 && !connConditionsPass(rec, f.conditions)) {
    return false;
  }
  return connMatchesQuery(rec, f.query);
}

// ---------------------------------------------------------------------------
// Saved connection filter presets (filesDir/requests_filters.json).
// ---------------------------------------------------------------------------

/** Parses the persisted preset list; malformed rows and unknown fields/ops are dropped. */
export function parseConnPresets(text: string): ConnFilterPreset[] {
  const out: ConnFilterPreset[] = [];
  if (text.trim() === '') {
    return out;
  }
  try {
    const raw = JSON.parse(text) as Object;
    for (const item of asObjectArray(raw)) {
      const r = asRecord(item);
      if (r === null) {
        continue;
      }
      const name = recStr(r, 'name', '').trim();
      if (name === '') {
        continue;
      }
      const f: ConnFilter = emptyConnFilter();
      f.status = recStr(r, 'status', 'all');
      f.query = recStr(r, 'query', '');
      f.host = recStr(r, 'host', '');
      f.process = recStr(r, 'process', '');
      f.rule = recStr(r, 'rule', '');
      f.chain = recStr(r, 'chain', '');
      const conds: ConnCondition[] = [];
      for (const craw of asObjectArray(r['conditions'])) {
        const cr = asRecord(craw);
        if (cr === null) {
          continue;
        }
        const field = recStr(cr, 'field', '');
        const op = recStr(cr, 'op', 'contains');
        const value = recStr(cr, 'value', '');
        if (CONN_CONDITION_FIELDS.indexOf(field) < 0 || CONN_CONDITION_OPS.indexOf(op) < 0 || value.trim() === '') {
          continue;
        }
        conds.push({ field: field, op: op, value: value });
      }
      f.conditions = conds;
      out.push({ name: name, filter: f });
    }
  } catch (err) {
    return [];
  }
  return out;
}

/** JSON shapes written to filesDir/requests_filters.json. */
interface ConnConditionJson {
  field: string;
  op: string;
  value: string;
}

interface ConnPresetJson {
  name: string;
  status: string;
  query: string;
  host: string;
  process: string;
  rule: string;
  chain: string;
  conditions: ConnConditionJson[];
}

export function serializeConnPresets(presets: ConnFilterPreset[]): string {
  const rows: ConnPresetJson[] = [];
  for (const p of presets) {
    const conds: ConnConditionJson[] = [];
    for (const c of p.filter.conditions) {
      conds.push({ field: c.field, op: c.op, value: c.value });
    }
    rows.push({
      name: p.name,
      status: p.filter.status,
      query: p.filter.query,
      host: p.filter.host,
      process: p.filter.process,
      rule: p.filter.rule,
      chain: p.filter.chain,
      conditions: conds
    });
  }
  return JSON.stringify(rows);
}

export function sortConnRecords(rows: ConnRecord[], sort: string): ConnRecord[] {
  const out = rows.slice();
  if (sort === 'time_asc') {
    out.sort((a: ConnRecord, b: ConnRecord) => a.info.start - b.info.start);
  } else if (sort === 'upload_desc') {
    out.sort((a: ConnRecord, b: ConnRecord) => b.info.upload - a.info.upload);
  } else if (sort === 'download_desc') {
    out.sort((a: ConnRecord, b: ConnRecord) => b.info.download - a.info.download);
  } else if (sort === 'host_asc') {
    out.sort((a: ConnRecord, b: ConnRecord) => connHost(a.info).localeCompare(connHost(b.info)));
  } else if (sort === 'rule_asc') {
    out.sort((a: ConnRecord, b: ConnRecord) => a.info.rule.localeCompare(b.info.rule));
  } else if (sort === 'duration_desc') {
    out.sort((a: ConnRecord, b: ConnRecord) => connDuration(b) - connDuration(a));
  } else {
    out.sort((a: ConnRecord, b: ConnRecord) => b.info.start - a.info.start);
  }
  return out;
}

/** Milliseconds: endedAt (or now) minus start. */
export function connDuration(rec: ConnRecord): number {
  const end = rec.closedAt > 0 ? rec.closedAt : Date.now();
  const d = end - rec.info.start;
  return d > 0 ? d : 0;
}

export function filterConnRecords(records: ConnRecord[], f: ConnFilter): ConnRecord[] {
  const kept = records.filter((r: ConnRecord) => connMatches(r, f));
  return sortConnRecords(kept, f.sort);
}

export interface ConnFacets {
  hosts: string[];
  processes: string[];
  rules: string[];
  chains: string[];
  apps: string[];
}

export const MAX_FACET_VALUES: number = 24;

function pushUnique(list: string[], value: string, cap: number): void {
  if (value === '' || list.indexOf(value) >= 0 || list.length >= cap) {
    return;
  }
  list.push(value);
}

/** Facet values over the records (excluding nothing: the filter narrows itself by picking one). */
export function buildConnFacets(records: ConnRecord[]): ConnFacets {
  const hosts: string[] = [];
  const processes: string[] = [];
  const rules: string[] = [];
  const chains: string[] = [];
  const apps: string[] = [];
  for (const rec of records) {
    const info = rec.info;
    pushUnique(hosts, connHost(info), MAX_FACET_VALUES);
    if (info.process !== undefined) {
      pushUnique(processes, info.process, MAX_FACET_VALUES);
      pushUnique(apps, info.process, MAX_FACET_VALUES);
    }
    pushUnique(rules, info.rule, MAX_FACET_VALUES);
    pushUnique(chains, connLastChain(info), MAX_FACET_VALUES);
  }
  hosts.sort();
  processes.sort();
  rules.sort();
  chains.sort();
  apps.sort();
  return { hosts: hosts, processes: processes, rules: rules, chains: chains, apps: apps };
}

export interface ConnTotals {
  active: number;
  upload: number;
  download: number;
  failed: number;
}

export function connPercent(used: number, limit: number): number {
  if (!isFinite(limit) || limit <= 0) {
    return 0;
  }
  const p = (used / limit) * 100;
  return p > 100 ? 100 : p;
}

export function connTotals(records: ConnRecord[]): ConnTotals {
  let active = 0;
  let upload = 0;
  let download = 0;
  let failed = 0;
  for (const rec of records) {
    if (rec.status === 'active') {
      active++;
      upload += rec.info.upload;
      download += rec.info.download;
    }
    if (connIsFailed(rec)) {
      failed++;
    }
  }
  return { active: active, upload: upload, download: download, failed: failed };
}

/** Connections of the same run related to `id` (same host, shared process or rule). */
export function relatedConnections(records: ConnRecord[], id: string): ConnRecord[] {
  let target: ConnRecord | null = null;
  for (const rec of records) {
    if (rec.info.id === id) {
      target = rec;
      break;
    }
  }
  if (target === null) {
    return [];
  }
  const host = connHost(target.info);
  const out: ConnRecord[] = [];
  for (const rec of records) {
    if (rec.info.id === id) {
      continue;
    }
    let shared = false;
    if (connHost(rec.info) === host && host !== 'unknown') {
      shared = true;
    }
    if (!shared && target.info.process !== undefined && rec.info.process === target.info.process && target.info.process !== '') {
      shared = true;
    }
    if (!shared && target.info.rule !== '' && rec.info.rule === target.info.rule) {
      // same rule alone is weak: require the same rule payload or host suffix
      if (target.info.rulePayload !== '' && rec.info.rulePayload === target.info.rulePayload) {
        shared = true;
      }
    }
    if (shared) {
      out.push(rec);
    }
  }
  if (out.length > 50) {
    out.length = 50;
  }
  return out;
}

// ---------------------------------------------------------------------------
// DNS (dns.watch → DnsEntry from CoreModels; dns.query → DnsQueryResult).
// ---------------------------------------------------------------------------

export interface DnsQuestion {
  name: string;
  qtype: number;
  qclass: number;
}

export interface DnsRecord {
  name: string;
  rtype: number;
  ttl: number;
  data: string;
}

export interface DnsQueryResult {
  rcodeName?: string;
  rcode: number;
  questions: DnsQuestion[];
  truncated: boolean;
  recursionDesired: boolean;
  recursionAvailable: boolean;
  authenticData: boolean;
  checkingDisabled: boolean;
  answers: DnsRecord[];
  authorities: DnsRecord[];
  additionals: DnsRecord[];
}

/** DNS rtype numbers → mnemonic (IANA). */
export function dnsTypeName(rtype: number): string {
  if (rtype === 1) {
    return 'A';
  }
  if (rtype === 2) {
    return 'NS';
  }
  if (rtype === 5) {
    return 'CNAME';
  }
  if (rtype === 6) {
    return 'SOA';
  }
  if (rtype === 12) {
    return 'PTR';
  }
  if (rtype === 15) {
    return 'MX';
  }
  if (rtype === 16) {
    return 'TXT';
  }
  if (rtype === 28) {
    return 'AAAA';
  }
  if (rtype === 33) {
    return 'SRV';
  }
  if (rtype === 64) {
    return 'SVCB';
  }
  if (rtype === 65) {
    return 'HTTPS';
  }
  if (rtype === 255) {
    return 'ANY';
  }
  return 'TYPE' + rtype.toString();
}

/** DNS rcode numbers → mnemonic (RFC 1035 / 6895). */
export function dnsRcodeName(rcode: number): string {
  if (rcode === 0) {
    return 'NOERROR';
  }
  if (rcode === 1) {
    return 'FORMERR';
  }
  if (rcode === 2) {
    return 'SERVFAIL';
  }
  if (rcode === 3) {
    return 'NXDOMAIN';
  }
  if (rcode === 4) {
    return 'NOTIMP';
  }
  if (rcode === 5) {
    return 'REFUSED';
  }
  return 'RCODE' + rcode.toString();
}

function parseDnsQuestions(value: Object | null): DnsQuestion[] {
  const out: DnsQuestion[] = [];
  for (const raw of asObjectArray(value)) {
    const r = asRecord(raw);
    if (r !== null) {
      out.push({
        name: recStr(r, 'name', ''),
        qtype: recNum(r, 'qtype', 0),
        qclass: recNum(r, 'qclass', 0)
      });
    }
  }
  return out;
}

function parseDnsRecords(value: Object | null): DnsRecord[] {
  const out: DnsRecord[] = [];
  for (const raw of asObjectArray(value)) {
    const r = asRecord(raw);
    if (r !== null) {
      out.push({
        name: recStr(r, 'name', ''),
        rtype: recNum(r, 'rtype', 0),
        ttl: recNum(r, 'ttl', 0),
        data: recStr(r, 'data', '')
      });
    }
  }
  return out;
}

export function parseDnsQueryResult(value: Object | null): DnsQueryResult | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  return {
    rcodeName: recStr(rec, 'rcodeName', ''),
    rcode: recNum(rec, 'rcode', 0),
    questions: parseDnsQuestions(rec['questions']),
    truncated: recBool(rec, 'truncated', false),
    recursionDesired: recBool(rec, 'recursionDesired', false),
    recursionAvailable: recBool(rec, 'recursionAvailable', false),
    authenticData: recBool(rec, 'authenticData', false),
    checkingDisabled: recBool(rec, 'checkingDisabled', false),
    answers: parseDnsRecords(rec['answers']),
    authorities: parseDnsRecords(rec['authorities']),
    additionals: parseDnsRecords(rec['additionals'])
  };
}

/** A dns.watch entry counts as failed when it carries an error or a failure rcode. */
export function dnsEntryFailed(entry: DnsEntry): boolean {
  if (entry.error !== '') {
    return true;
  }
  const rc = entry.rcode.toUpperCase();
  return rc !== '' && rc !== 'NOERROR' && rc !== '0';
}

/** dns.query mnemonic (A / AAAA / ...) → wire qtype number. */
export function dnsQtypeNumber(name: string): number {
  const q = name.trim().toUpperCase();
  if (q === 'A') {
    return 1;
  }
  if (q === 'NS') {
    return 2;
  }
  if (q === 'CNAME') {
    return 5;
  }
  if (q === 'SOA') {
    return 6;
  }
  if (q === 'PTR') {
    return 12;
  }
  if (q === 'MX') {
    return 15;
  }
  if (q === 'TXT') {
    return 16;
  }
  if (q === 'AAAA') {
    return 28;
  }
  if (q === 'SRV') {
    return 33;
  }
  if (q === 'HTTPS') {
    return 65;
  }
  if (q === 'ANY') {
    return 255;
  }
  return 0;
}

// ---------------------------------------------------------------------------
// MITM exchanges (HTTP segment + connection detail HTTP tab).
// ---------------------------------------------------------------------------

export interface MitmApp {
  process: string;
  processPath: string;
  uid?: number;
}

export interface MitmExchangeSummary {
  id: number;
  start: string;
  pending: boolean;
  duration: number;
  method: string;
  url: string;
  status: number;
  requestSize: number;
  responseSize: number;
  error: string;
  host: string;
  path: string;
  contentType: string;
  statusClass: string;
  kind: string;
  rewritten: boolean;
  actionKinds: string[];
  answer: string;
  connectionId?: number;
  app?: MitmApp;
}

export interface MitmAction {
  kind: string;
  phase: string;
  detail: string;
  module: string;
}

export interface MitmRouteNote {
  rule: string;
  rulePayload: string;
  chains: string[];
}

export interface HeaderLine {
  name: string;
  value: string;
}

export interface MitmExchangeDetail {
  summary: MitmExchangeSummary;
  connection: string;
  originalUrl: string;
  proto: string;
  reason: string;
  ttfb: number;
  requestHeader: HeaderLine[];
  responseHeader: HeaderLine[];
  actions: MitmAction[];
  route?: MitmRouteNote;
}

export interface MitmBody {
  /** base64, as sent by the core. */
  data: string;
  truncated: boolean;
  encoding: string;
}

export interface MitmFacetCounts {
  status: Record<string, number>;
  method: Record<string, number>;
  kind: Record<string, number>;
  app: Record<string, number>;
}

export interface MitmQueryAnswer {
  capturing: boolean;
  since?: string;
  version: number;
  oldest: number;
  held: number;
  matched: number;
  exchanges: MitmExchangeSummary[];
  next?: number;
  unmatched: number[];
  facets: MitmFacetCounts | null;
  medianDuration?: number;
}

export interface MitmExchangesList {
  capturing: boolean;
  since?: string;
  exchanges: MitmExchangeSummary[];
  closed: boolean;
}

export interface MitmQueryFilter {
  statuses: string[];
  methods: string[];
  kinds: string[];
  hosts: string[];
  apps: string[];
  rewritten?: boolean;
  slowMs?: number;
  text: string;
  from?: number;
  to?: number;
}

export function emptyMitmFilter(): MitmQueryFilter {
  return { statuses: [], methods: [], kinds: [], hosts: [], apps: [], text: '' };
}

export function mitmFilterEmpty(f: MitmQueryFilter): boolean {
  return f.statuses.length === 0 && f.methods.length === 0 && f.kinds.length === 0 && f.hosts.length === 0 &&
    f.apps.length === 0 && f.text === '' && f.rewritten === undefined && f.slowMs === undefined &&
    f.from === undefined && f.to === undefined;
}

function parseMitmApp(value: Object | null): MitmApp | undefined {
  const rec = asRecord(value);
  if (rec === null) {
    return undefined;
  }
  const app: MitmApp = {
    process: recStr(rec, 'process', ''),
    processPath: recStr(rec, 'process-path', '')
  };
  const uid = recOptNum(rec, 'uid');
  if (uid !== undefined) {
    app.uid = uid;
  }
  return app;
}

export function parseMitmExchangeSummary(value: Object | null): MitmExchangeSummary | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const s: MitmExchangeSummary = {
    id: recNum(rec, 'id', 0),
    start: recStr(rec, 'start', ''),
    pending: recBool(rec, 'pending', false),
    duration: recNum(rec, 'duration', 0),
    method: recStr(rec, 'method', ''),
    url: recStr(rec, 'url', ''),
    status: recNum(rec, 'status', 0),
    requestSize: recNum(rec, 'request-size', 0),
    responseSize: recNum(rec, 'response-size', 0),
    error: recStr(rec, 'error', ''),
    host: recStr(rec, 'host', ''),
    path: recStr(rec, 'path', ''),
    contentType: recStr(rec, 'content-type', ''),
    statusClass: recStr(rec, 'status-class', ''),
    kind: recStr(rec, 'kind', ''),
    rewritten: recBool(rec, 'rewritten', false),
    actionKinds: [],
    answer: ''
  };
  for (const raw of asObjectArray(rec['action-kinds'])) {
    s.actionKinds.push(String(raw));
  }
  const ans = recOptStr(rec, 'answer');
  if (ans !== undefined) {
    s.answer = ans;
  }
  const connId = recOptNum(rec, 'connection-id');
  if (connId !== undefined) {
    s.connectionId = connId;
  }
  const app = parseMitmApp(rec['app']);
  if (app !== undefined) {
    s.app = app;
  }
  return s;
}

function parseHeaders(value: Object | null): HeaderLine[] {
  const rec = asRecord(value);
  if (rec === null) {
    return [];
  }
  const out: HeaderLine[] = [];
  const keys = Object.keys(rec);
  for (const k of keys) {
    const v = rec[k];
    let text = '';
    if (Array.isArray(v)) {
      const parts: string[] = [];
      for (const item of v as Object[]) {
        parts.push(String(item));
      }
      text = parts.join(', ');
    } else if (v !== undefined && v !== null) {
      text = String(v);
    }
    out.push({ name: k, value: text });
  }
  return out;
}

/** mitm.exchange result: {result: MitmExchange | null}. */
export function parseMitmExchangeDetail(value: Object | null): MitmExchangeDetail | null {
  const outer = asRecord(value);
  if (outer === null) {
    return null;
  }
  const rec = asRecord(outer['result']);
  if (rec === null) {
    return null;
  }
  const summary = parseMitmExchangeSummary(rec);
  if (summary === null) {
    return null;
  }
  const detail: MitmExchangeDetail = {
    summary: summary,
    connection: recStr(rec, 'connection', ''),
    originalUrl: recStr(rec, 'original-url', ''),
    proto: recStr(rec, 'proto', ''),
    reason: recStr(rec, 'reason', ''),
    ttfb: recNum(rec, 'ttfb', 0),
    requestHeader: parseHeaders(rec['request-header']),
    responseHeader: parseHeaders(rec['response-header']),
    actions: []
  };
  for (const raw of asObjectArray(rec['actions'])) {
    const a = asRecord(raw);
    if (a !== null) {
      detail.actions.push({
        kind: recStr(a, 'kind', ''),
        phase: recStr(a, 'phase', ''),
        detail: recStr(a, 'detail', ''),
        module: recStr(a, 'module', '')
      });
    }
  }
  const route = asRecord(rec['route']);
  if (route !== null) {
    const chains: string[] = [];
    for (const raw of asObjectArray(route['chains'])) {
      chains.push(String(raw));
    }
    detail.route = {
      rule: recStr(route, 'rule', ''),
      rulePayload: recStr(route, 'rule-payload', ''),
      chains: chains
    };
  }
  return detail;
}

/** mitm.body result: {result: {data, truncated?, encoding?} | null}. */
export function parseMitmBody(value: Object | null): MitmBody | null {
  const outer = asRecord(value);
  if (outer === null) {
    return null;
  }
  const rec = asRecord(outer['result']);
  if (rec === null) {
    return null;
  }
  return {
    data: recStr(rec, 'data', ''),
    truncated: recBool(rec, 'truncated', false),
    encoding: recStr(rec, 'encoding', '')
  };
}

function parseFacetMap(value: Object | null): Record<string, number> {
  const out: Record<string, number> = {};
  const rec = asRecord(value);
  if (rec === null) {
    return out;
  }
  const keys = Object.keys(rec);
  for (const k of keys) {
    out[k] = recNum(rec, k, 0);
  }
  return out;
}

/** mitm.query answer (MitmQueryAnswer). */
export function parseMitmQueryAnswer(value: Object | null): MitmQueryAnswer | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const exchanges: MitmExchangeSummary[] = [];
  for (const raw of asObjectArray(rec['exchanges'])) {
    const s = parseMitmExchangeSummary(raw);
    if (s !== null) {
      exchanges.push(s);
    }
  }
  const unmatched: number[] = [];
  for (const raw of asObjectArray(rec['unmatched'])) {
    const n = Number(raw);
    if (isFinite(n)) {
      unmatched.push(n);
    }
  }
  const answer: MitmQueryAnswer = {
    capturing: recBool(rec, 'capturing', false),
    version: recNum(rec, 'version', 0),
    oldest: recNum(rec, 'oldest', 0),
    held: recNum(rec, 'held', 0),
    matched: recNum(rec, 'matched', 0),
    exchanges: exchanges,
    unmatched: unmatched,
    facets: null
  };
  const since = recOptStr(rec, 'since');
  if (since !== undefined) {
    answer.since = since;
  }
  const next = recOptNum(rec, 'next');
  if (next !== undefined) {
    answer.next = next;
  }
  const median = recOptNum(rec, 'median-duration');
  if (median !== undefined) {
    answer.medianDuration = median;
  }
  const facets = asRecord(rec['facets']);
  if (facets !== null) {
    answer.facets = {
      status: parseFacetMap(facets['status']),
      method: parseFacetMap(facets['method']),
      kind: parseFacetMap(facets['kind']),
      app: parseFacetMap(facets['app'])
    };
  }
  return answer;
}

/** mitm.exchanges result: {result: {capturing, since?, exchanges, closed}}. */
export function parseMitmExchangesList(value: Object | null): MitmExchangesList {
  const out: MitmExchangesList = { capturing: false, exchanges: [], closed: false };
  const outer = asRecord(value);
  if (outer === null) {
    return out;
  }
  const rec = asRecord(outer['result']);
  if (rec === null) {
    return out;
  }
  out.capturing = recBool(rec, 'capturing', false);
  out.closed = recBool(rec, 'closed', false);
  const since = recOptStr(rec, 'since');
  if (since !== undefined) {
    out.since = since;
  }
  for (const raw of asObjectArray(rec['exchanges'])) {
    const s = parseMitmExchangeSummary(raw);
    if (s !== null) {
      out.exchanges.push(s);
    }
  }
  return out;
}

export function isSuccessStatus(statusClass: string, status: number): boolean {
  if (statusClass === '1xx' || statusClass === '2xx' || statusClass === '3xx') {
    return true;
  }
  if (statusClass === '') {
    return status >= 100 && status < 400;
  }
  return false;
}
