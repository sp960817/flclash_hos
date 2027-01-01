/**
 * WS5 Requests RPC facade — the only place the Requests/Logs screens call the core.
 *
 * Every method goes through ConcordCore.get().request(method, params) (the
 * WS0 extension point, docs/ARCHITECTURE.md §6.1). Methods used here
 * (concord @ c6d556a schema/api.json):
 *   connection.close {ids?[u64], all?}
 *   dns.query        {name, qtype?}      → DnsQueryResult (rcode int, questions, answers, ...)
 *   dns.flushFakeIp  {}
 *   dns.clearCache   {}
 *   rule.list        {}                  → {rules:[{type,payload,target}]}
 *   core.stats       {view:'detail'}     → CoreStats
 *   mitm.query       {filter?, before?, limit?, since?, facets?, rateFrom?} → MitmQueryAnswer
 *   mitm.exchange    {id}                → {result: MitmExchange | null}
 *   mitm.exchanges   {connection}        → {result: {capturing, since?, exchanges, closed}}
 *   mitm.body        {id, response}      → {result: {data(base64), truncated?, encoding?} | null}
 *
 * Streams (dns.watch / log.watch / connection.watch) are opened through the
 * ConcordCore stream layer (watchDns / watchLogs / unwatch).
 */
import { util } from '@kit.ArkTS';
import { ConcordCore, Params } from './ConcordCore';
import { RpcParams } from './JsonRpc';
import {
  CoreStats,
  DnsEntry,
  LogEntry,
  RpcError,
  RuleEntry,
  parseCoreStats,
  parseRuleList
} from './models/CoreModels';
import {
  DnsQueryResult,
  MitmBody,
  MitmExchangeDetail,
  MitmExchangesList,
  MitmQueryAnswer,
  MitmQueryFilter,
  mitmFilterEmpty,
  parseDnsQueryResult,
  parseMitmBody,
  parseMitmExchangeDetail,
  parseMitmExchangesList,
  parseMitmQueryAnswer
} from './models/RequestsModels';

/** Error text for a failed request (RpcError kind + message when available). */
export function requestsErrorText(err: Object | null): string {
  if (err instanceof RpcError) {
    const e = err as RpcError;
    return e.kind !== '' ? e.kind + ': ' + e.message : e.message;
  }
  if (err instanceof Error) {
    return (err as Error).message;
  }
  return 'request failed';
}

function buildMitmFilter(f: MitmQueryFilter): RpcParams {
  const m: RpcParams = {};
  if (f.statuses.length > 0) {
    m['statuses'] = f.statuses;
  }
  if (f.methods.length > 0) {
    m['methods'] = f.methods;
  }
  if (f.kinds.length > 0) {
    m['kinds'] = f.kinds;
  }
  if (f.hosts.length > 0) {
    m['hosts'] = f.hosts;
  }
  if (f.apps.length > 0) {
    m['apps'] = f.apps;
  }
  if (f.rewritten !== undefined) {
    m['rewritten'] = f.rewritten;
  }
  if (f.slowMs !== undefined) {
    m['slowMs'] = f.slowMs;
  }
  if (f.text !== '') {
    m['text'] = f.text;
  }
  if (f.from !== undefined) {
    m['from'] = f.from;
  }
  if (f.to !== undefined) {
    m['to'] = f.to;
  }
  return m;
}

export class RequestsApi {
  /** connection.close {ids:[u64]} */
  static async closeConnections(ids: number[]): Promise<void> {
    await ConcordCore.get().request('connection.close', new Params().set('ids', ids).build());
  }

  /** connection.close {all:true} */
  static async closeAll(): Promise<void> {
    await ConcordCore.get().request('connection.close', new Params().set('all', true).build());
  }

  /** rule.list → RuleEntry[] (connection detail rule lookup). */
  static async ruleList(): Promise<RuleEntry[]> {
    try {
      return parseRuleList(await ConcordCore.get().request('rule.list'));
    } catch (err) {
      return [];
    }
  }

  /** core.stats {view:'detail'} → CoreStats (memory detail page). */
  static async statsDetail(): Promise<CoreStats | null> {
    try {
      return parseCoreStats(await ConcordCore.get().request('core.stats',
        new Params().set('view', 'detail').build()));
    } catch (err) {
      return null;
    }
  }

  /** dns.query {name, qtype?} → DnsQueryResult. */
  static async dnsQuery(name: string, qtype: string = ''): Promise<DnsQueryResult | null> {
    const p = new Params().set('name', name);
    if (qtype !== '') {
      p.set('qtype', qtype.toUpperCase());
    }
    return parseDnsQueryResult(await ConcordCore.get().request('dns.query', p.build(), 10000));
  }

  /** dns.flushFakeIp {} — clears the fake-ip pool mapping. */
  static async flushFakeIp(): Promise<void> {
    await ConcordCore.get().request('dns.flushFakeIp');
  }

  /** dns.clearCache {} (ConcordCore.clearDnsCache). */
  static async clearDnsCache(): Promise<void> {
    await ConcordCore.get().clearDnsCache();
  }

  /**
   * mitm.query: one page of the capture, newest first. `before` = the `next`
   * of the page before (0 = first page); `limit` 1..64 (schema caps at 64).
   */
  static async mitmQuery(filter: MitmQueryFilter, before: number = 0, limit: number = 64,
    facets: boolean = true): Promise<MitmQueryAnswer | null> {
    const p = new Params();
    if (!mitmFilterEmpty(filter)) {
      const wire = new Params().set('text', filter.text).set('hosts', filter.hosts).build();
      p.set('filter', wire);
    }
    if (before > 0) {
      p.set('before', before);
    }
    p.set('limit', limit > 64 ? 64 : (limit < 1 ? 1 : limit));

    return parseMitmQueryAnswer(await ConcordCore.get().request('mitm.query', p.build(), 15000));
  }

  /** mitm.exchange {id} → MitmExchangeDetail | null (null when the capture no longer holds it). */
  static async mitmExchange(id: number): Promise<MitmExchangeDetail | null> {
    return parseMitmExchangeDetail(await ConcordCore.get().request('mitm.exchange',
      new Params().set('id', id).build(), 10000));
  }

  /** mitm.exchanges {connection} → the exchanges of one decrypted connection. */
  static async mitmExchanges(connectionId: number): Promise<MitmExchangesList> {
    try {
      return parseMitmExchangesList(await ConcordCore.get().request('mitm.exchanges',
        new Params().set('connection', connectionId).build(), 10000));
    } catch (err) {
      return { capturing: false, exchanges: [], closed: false };
    }
  }

  /** mitm.body {id, response} → MitmBody | null (null when evicted). */
  static async mitmBody(id: number, response: boolean): Promise<MitmBody | null> {
    return parseMitmBody(await ConcordCore.get().request('mitm.body',
      new Params().set('id', id).set('response', response).build(), 15000));
  }

  /** Decodes the base64 body the core returns (`MitmBody.data`). */
  static decodeBodyText(b64: string): string {
    if (b64 === '') {
      return '';
    }
    try {
      const helper = new util.Base64Helper();
      const bytes = helper.decodeSync(b64);
      return util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(bytes);
    } catch (err) {
      return b64;
    }
  }

  // ---- streams (ConcordCore stream layer) ---------------------------------

  /** Opens dns.watch once (one active subscription per kind; already-open is kept). */
  static async watchDns(): Promise<boolean> {
    return await ConcordCore.get().watchDns();
  }

  static unwatchDns(): void {
    ConcordCore.get().unwatch('dns');
  }

  /** Level chips: replaces the logs stream with `log.watch {level?, ignoreLogLevel?}`. */
  static async watchLogs(level: string, ignoreLogLevel: boolean = false): Promise<boolean> {
    const core = ConcordCore.get();
    core.unwatch('logs');
    if (level === '' || level === 'all') {
      return await core.watchLogs(undefined, ignoreLogLevel);
    }
    return await core.watchLogs(level, ignoreLogLevel);
  }

  /** Restores the logs stream to the core default (used when leaving LogsView). */
  static async restoreLogs(): Promise<boolean> {
    const core = ConcordCore.get();
    core.unwatch('logs');
    return await core.watchLogs(undefined, false);
  }
}

/** Convenience for tests/diagnostics: one DNS entry as a line. */
export function dnsEntryLine(e: DnsEntry): string {
  const ans = e.answers.length > 0 ? e.answers.join(', ') : (e.rcode !== '' ? e.rcode : '-');
  return e.domain + ' ' + e.type + ' ' + ans;
}

/** Convenience for tests/diagnostics: one log entry as a line (copy format). */
export function logEntryLine(e: LogEntry): string {
  return '[' + e.level + '] ' + e.text;
}
