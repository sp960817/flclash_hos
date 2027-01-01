import { ensureMitmState, MitmState } from '../../services/state/MitmState';
/**
 * Requests — FlClash v0.9.7 views/connection/requests.dart on HarmonyOS.
 *
 * Three segments: Connections / HTTP / DNS.
 *  - Connections: live connection.watch run log (open + closed) with search,
 *    status chips, facets (host/process/rule/chain), sort, row close + close
 *    active/all, tap → ConnectionDetail (metadata, chains, rule, timing,
 *    process, related, per-connection HTTP via mitm.exchanges).
 *  - HTTP: mitm.query pages (64 per page, 'load more' with the `next`
 *    cursor, polled while shown, facets count line), tap → ExchangeDetail
 *    (mitm.exchange / mitm.body).
 *  - DNS: dns.watch feed, cached/failed badges, search, tap → DnsDetail
 *    (dns.query), flush fake-ip + clear DNS cache.
 * The Memory button opens the core.stats {view:'detail'} page as an overlay.
 *
 * Visual language follows FlClash v0.9.7 records UI: minute group headers,
 * DecorationListItem-style cards (inset label well, tonal record labels,
 * tabular trailing figures), tonal pill filters, and SectionCard detail panes.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { formatBytes } from '../../services/Models';
import { DnsEntry } from '../../services/models/CoreModels';
import {
  CONN_CONDITION_FIELDS,
  CONN_CONDITION_OPS,
  ConnCondition,
  ConnFacets,
  ConnFilterPreset,
  ConnRecord,
  ConnTotals,
  MitmExchangeSummary,
  connIsFailed,
  connLastChain
} from '../../services/models/RequestsModels';
import { RequestsState } from '../../services/state/RequestsState';
import { SegmentedControl, ChoiceChips } from '../common/SegmentedControl';
import { SearchField } from '../common/SearchField';
import { ConnectionDetail } from './ConnectionDetail';
import { DnsDetail } from './DnsDetail';
import { ExchangeDetail } from './ExchangeDetail';
import { LiveListSource } from './LiveListSource';
import { MemoryDetailPage } from './MemoryDetailPage';
import { clockHms, formatDuration, hostPort, rfc3339Millis } from './Format';
import {
  EmptyHint,
  NoticeBanner,
  RecordWell,
  ToneLabel,
  httpStatusColor,
  initialOf,
  lifetimeText,
  millisText,
  minuteKey,
  minuteLabel,
  toneBg
} from './RecordsUi';

/** One option of a chip row. */
export class FilterOption {
  value: string = '';
  label: string = '';
  selected: boolean = false;

  constructor(value: string, label: string, selected: boolean = false) {
    this.value = value;
    this.label = label;
    this.selected = selected;
  }
}

/** Flattened list row: a minute header or one record. */
class RecordListRow {
  key: string = '';
  header: boolean = false;
  label: string = '';
  count: number = 0;
  conn: ConnRecord | null = null;
  dns: DnsEntry | null = null;
  exchange: MitmExchangeSummary | null = null;
}

const SEGMENT_CONNECTIONS: string = 'connections';
const SEGMENT_HTTP: string = 'http';
const SEGMENT_DNS: string = 'dns';
const HTTP_POLL_MS: number = 1500;

@Component
export struct RequestsView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @StorageProp('appForeground') @Watch('syncActivity') foreground: boolean = true;
  @State hasRows: boolean = false;
  @State rev: number = 0;
  @State areaVisible: boolean = false;
  @State segment: string = SEGMENT_CONNECTIONS;
  @State filterOpen: boolean = false;
  @State showMemory: boolean = false;
  @State manualDnsName: string = '';
  // ---- condition editor sheet (FlClash connection_conditions.dart) ---------
  @State condSheetOpen: boolean = false;
  @State condField: string = 'host';
  @State condOp: string = 'contains';
  @State condValue: string = '';
  @State presetName: string = '';
  private state: RequestsState = RequestsState.get();
  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;
  private pollTimer: number = -1;

  private pending: number = -1;
  private connections: LiveListSource<RecordListRow> = new LiveListSource<RecordListRow>();
  private exchanges: LiveListSource<RecordListRow> = new LiveListSource<RecordListRow>();
  private queries: LiveListSource<RecordListRow> = new LiveListSource<RecordListRow>();
  private lastRecords: ConnRecord[] | null = null;
  private lastFilter: string = '';
  private lastSecond: number = -1;
  private lastExchanges: MitmExchangeSummary[] | null = null;
  private dnsHead: DnsEntry | undefined = undefined;
  private lastDnsFilter: string = '';
  private facetRecords: ConnRecord[] | null = null;
  private cachedFacets: ConnFacets = { hosts: [], processes: [], rules: [], chains: [], apps: [] };

  aboutToAppear(): void {
    this.state.retainPage();
    this.unsub = this.store.subscribe(() => {
      if (this.foreground && this.areaVisible && !this.showMemory && this.pending === -1) {
        this.pending = setTimeout(() => {
          this.pending = -1;
          this.refreshView();
        }, 100);
      }
    }, ['requests', 'core', 'route', 'events']);
    this.syncActivity();
  }

  private cancelRefresh(): void {
    if (this.pending !== -1) {
      clearTimeout(this.pending);
      this.pending = -1;
    }
  }

  private refreshView(): void {
    this.rev++;
    if (this.state.exchangeId !== 0 || this.manualDnsName !== '' ||
      (this.segment === SEGMENT_CONNECTIONS && this.state.selectedConnId !== '') ||
      (this.segment === SEGMENT_DNS && this.state.selectedDnsId >= 0)) {
      return;
    }
    if (this.segment === SEGMENT_HTTP) {
      // The service replaces exchange and connection arrays but prepends DNS entries in place.
      if (this.lastExchanges !== this.state.mitmExchanges) {
        this.lastExchanges = this.state.mitmExchanges;
        this.exchanges.replace(this.httpListRows());
      }
      this.hasRows = this.exchanges.totalCount() > 0;
    } else if (this.segment === SEGMENT_DNS) {
      const filter = this.state.dnsStatus + ':' + this.state.dnsQuery;
      if (this.dnsHead !== this.state.dns[0] || this.lastDnsFilter !== filter) {
        this.dnsHead = this.state.dns[0];
        this.lastDnsFilter = filter;
        this.queries.replace(this.dnsListRows());
      }
      this.hasRows = this.queries.totalCount() > 0;
    } else {
      const filter = JSON.stringify(this.state.connFilter);
      const second = Math.floor(Date.now() / 1000);
      if (this.lastRecords !== this.state.records || this.lastFilter !== filter || this.lastSecond !== second) {
        this.lastRecords = this.state.records;
        this.lastFilter = filter;
        this.lastSecond = second;
        this.connections.replace(this.connListRows());
      }
      this.hasRows = this.connections.totalCount() > 0;
    }
  }

  aboutToDisappear(): void {
    this.cancelRefresh();
    this.areaVisible = false;
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
    this.stopPoll();
    this.state.stopDnsWatch();
    this.state.releasePage();
    this.state.clearConnectionSelection();
    this.state.closeExchange();
    this.state.clearDnsSelection();
  }

  // ---- navigation ---------------------------------------------------------

  private onSegment(seg: string): void {
    if (seg === this.segment) {
      return;
    }
    this.segment = seg;
    this.syncActivity();
  }

  private syncActivity(): void {
    this.cancelRefresh();
    this.stopPoll();
    const active = this.foreground && this.areaVisible && !this.showMemory && this.unsub !== null;
    // Remote DNS watch follows real foreground + page + segment visibility.
    this.state.setDnsSegmentVisible(active && this.segment === SEGMENT_DNS);
    if (!active) {
      return;
    }
    this.refreshView();
    if (this.segment === SEGMENT_HTTP) {
      this.pollHttp();
      this.pollTimer = setInterval(() => this.pollHttp(), HTTP_POLL_MS);
    }
  }

  private pollHttp(): void {
    if (this.state.exchangeId === 0 && !this.state.mitmLoading) {
      this.state.refreshMitm().catch(() => {
        // lastError is set by the state
      });
    }
  }

  private stopPoll(): void {
    if (this.pollTimer !== -1) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  // ---- options ------------------------------------------------------------

  private segmentLabels(): string[] {
    if (this.rev < 0) {
      return [];
    }
    return [Strings.t(K.connections), 'HTTP', 'DNS'];
  }

  private segmentValues(): string[] {
    return [SEGMENT_CONNECTIONS, SEGMENT_HTTP, SEGMENT_DNS];
  }

  private connStatusOptions(): FilterOption[] {
    const sel = this.rev >= 0 ? this.state.connFilter.status : '';
    return [
      new FilterOption('all', Strings.t(K.connectionsAll), sel === 'all'),
      new FilterOption('active', Strings.t(K.connectionsActive), sel === 'active'),
      new FilterOption('closed', Strings.t(K.connectionClosed), sel === 'closed'),
      new FilterOption('failed', Strings.t(K.connectionsFailed), sel === 'failed')
    ];
  }

  private connSortLabels(): string[] {
    if (this.rev < 0) {
      return [];
    }
    return [
      Strings.t(K.time) + ' ↓',
      Strings.t(K.time) + ' ↑',
      Strings.t(K.upload) + ' ↓',
      Strings.t(K.download) + ' ↓',
      Strings.t(K.duration) + ' ↓',
      Strings.t(K.host) + ' A-Z',
      Strings.t(K.rule) + ' A-Z'
    ];
  }

  private connSortValues(): string[] {
    return ['time_desc', 'time_asc', 'upload_desc', 'download_desc', 'duration_desc', 'host_asc', 'rule_asc'];
  }

  private dnsStatusOptions(): FilterOption[] {
    const sel = this.rev >= 0 ? this.state.dnsStatus : '';
    return [
      new FilterOption('all', Strings.t(K.connectionsAll), sel === 'all'),
      new FilterOption('cached', Strings.t(K.cache), sel === 'cached'),
      new FilterOption('failed', Strings.t(K.connectionsFailed), sel === 'failed')
    ];
  }

  // ---- data selectors -----------------------------------------------------

  private connRows(): ConnRecord[] {
    if (this.rev < 0) {
      return [];
    }
    return this.state.connRows();
  }

  private facets(): ConnFacets {
    if (this.rev < 0) {
      return { hosts: [], processes: [], rules: [], chains: [], apps: [] };
    }
    if (this.facetRecords !== this.state.records) {
      this.cachedFacets = this.state.connFacetsAll();
      this.facetRecords = this.state.records;
    }
    return this.cachedFacets;
  }

  private totals(): ConnTotals {
    if (this.rev < 0) {
      return { active: 0, upload: 0, download: 0, failed: 0 };
    }
    return this.state.connTotalsAll();
  }

  private dnsRows(): DnsEntry[] {
    if (this.rev < 0) {
      return [];
    }
    const q = this.state.dnsQuery.trim().toLowerCase();
    const status = this.state.dnsStatus;
    const out: DnsEntry[] = [];
    for (const e of this.state.dns) {
      if (status === 'cached' && !e.cached) {
        continue;
      }
      if (status === 'failed' && !this.dnsFailed(e)) {
        continue;
      }
      if (q !== '') {
        const hay = (e.domain + ' ' + e.type + ' ' + e.initiator + ' ' + e.upstream + ' ' + e.answers.join(' ')).toLowerCase();
        if (hay.indexOf(q) < 0) {
          continue;
        }
      }
      out.push(e);
    }
    return out;
  }

  private dnsFailed(e: DnsEntry): boolean {
    return e.timedOut === true || e.error !== '' || (e.rcode !== '' && e.rcode.toUpperCase() !== 'NOERROR' && e.rcode !== '0');
  }

  private mitmRows(): MitmExchangeSummary[] {
    if (this.rev < 0) {
      return [];
    }
    const status = this.state.mitmStatus;
    return status === '' ? this.state.mitmExchanges :
      this.state.mitmExchanges.filter((row: MitmExchangeSummary) => row.statusClass === status);
  }

  private mitmRowKey(ex: MitmExchangeSummary): string {
    return ex.id.toString() + ':' + ex.status.toString() + ':' + ex.duration.toString() + ':' + ex.pending.toString();
  }

  /** Active/total counters for the status chips of a segment. */
  private statusCount(kind: string, status: string): number {
    if (this.rev < 0) {
      return 0;
    }
    if (kind === 'conn') {
      if (status === 'all') {
        return this.state.records.length;
      }
      let n = 0;
      for (const r of this.state.records) {
        if (status === 'active' && r.status === 'active') {
          n++;
        } else if (status === 'closed' && r.status === 'closed') {
          n++;
        } else if (status === 'failed' && connIsFailed(r)) {
          n++;
        }
      }
      return n;
    }
    if (status === 'all') {
      return this.state.dns.length;
    }
    let n = 0;
    for (const e of this.state.dns) {
      if (status === 'cached' && e.cached) {
        n++;
      } else if (status === 'failed' && this.dnsFailed(e)) {
        n++;
      }
    }
    return n;
  }

  private connHeaderText(): string {
    if (this.rev < 0) {
      return '';
    }
    const t = this.totals();
    const route = this.routeStatusText();
    return Strings.t(K.connectionsActive) + ' ' + t.active.toString() + ' · ↑ ' + formatBytes(t.upload) +
      ' ↓ ' + formatBytes(t.download) + (route !== '' ? ' · ' + route : '');
  }

  private mitmHeaderText(): string {
    if (this.rev < 0) {
      return '';
    }
    return this.state.mitmMatched.toString() + ' / ' + this.state.mitmHeld.toString() +
      (this.state.mitmCapturing ? '' : ' · ' + Strings.t(K.mitm) + ': ' + Strings.t(K.no)) +
      (this.state.mitmMedianDuration >= 0 ? ' · ' + formatDuration(this.state.mitmMedianDuration) : '');
  }

  /** Live text helpers: each reads `rev` so the element updates on store changes. */
  private connQueryText(): string {
    return this.rev >= 0 ? this.state.connFilter.query : '';
  }

  private mitmTextValue(): string {
    return this.rev >= 0 ? this.state.mitmText : '';
  }

  private dnsQueryText(): string {
    return this.rev >= 0 ? this.state.dnsQuery : '';
  }

  private lastErrorText(): string {
    return this.rev >= 0 ? this.state.lastError : '';
  }

  private noticeText(): string {
    return this.rev >= 0 ? Strings.t(this.state.notice) : '';
  }

  private hasConnConditions(): boolean {
    if (this.rev < 0) {
      return false;
    }
    const f = this.state.connFilter;
    return f.host !== '' || f.process !== '' || f.rule !== '' || f.chain !== '' || f.conditions.length > 0;
  }

  // ---- condition helpers ---------------------------------------------------

  private conditions(): ConnCondition[] {
    if (this.rev < 0) {
      return [];
    }
    return this.state.connConditions();
  }

  private presets(): ConnFilterPreset[] {
    if (this.rev < 0) {
      return [];
    }
    return this.state.presets();
  }

  private condFieldLabel(field: string): string {
    if (field === 'host') {
      return Strings.t(K.host);
    }
    if (field === 'app') {
      return Strings.t(K.app);
    }
    if (field === 'exit') {
      return Strings.t(K.outboundExit);
    }
    if (field === 'rule') {
      return Strings.t(K.rule);
    }
    if (field === 'net') {
      return Strings.t(K.network);
    }
    if (field === 'state') {
      return Strings.t(K.status);
    }
    return 'IP';
  }

  private condFieldLabels(): string[] {
    const out: string[] = [];
    for (const f of CONN_CONDITION_FIELDS) {
      out.push(this.condFieldLabel(f));
    }
    return out;
  }

  private condOpLabel(op: string): string {
    if (op === 'contains') {
      return Strings.t(K.conditionContains);
    }
    if (op === 'equals') {
      return Strings.t(K.conditionEquals);
    }
    if (op === 'not_contains') {
      return Strings.t(K.conditionNotContains);
    }
    if (op === 'not_equals') {
      return Strings.t(K.conditionNotEquals);
    }
    return 'regex';
  }

  private condOpLabels(): string[] {
    const out: string[] = [];
    for (const op of CONN_CONDITION_OPS) {
      out.push(this.condOpLabel(op));
    }
    return out;
  }

  private conditionText(c: ConnCondition): string {
    return this.condFieldLabel(c.field) + ' · ' + this.condOpLabel(c.op) + ' · ' + c.value;
  }

  private addCondition(): void {
    const v = this.condValue.trim();
    if (v === '') {
      return;
    }
    this.state.addConnCondition(this.condField, this.condOp, v);
    this.condValue = '';
  }

  private conditionPreview(): string {
    if (this.rev < 0) {
      return '';
    }
    return Strings.t(K.conditionShows, [this.state.connRows().length]);
  }

  /** route.watch stamp + events.watch count, stored in AppStore (gap 14). */
  private routeStatusText(): string {
    if (this.rev < 0) {
      return '';
    }
    const r = this.store.latestRoute();
    const evs = this.store.recentCoreEvents().length;
    let out = '';
    if (r !== null) {
      out = 'route e' + r.epoch.toString() + ' v' + r.version.toString() + (r.running ? ' · on' : ' · off');
    }
    if (evs > 0) {
      out = out === '' ? ('events ' + evs.toString()) : (out + ' · events ' + evs.toString());
    }
    return out;
  }

  private dnsCountText(): string {
    return this.rev >= 0 ? this.state.dns.length.toString() : '';
  }

  private mitmEmptyText(): string {
    if (this.rev < 0) {
      return '';
    }
    return this.state.mitmLoading ? '…' : Strings.t(K.noData);
  }

  private mitmHintText(): string {
    if (this.rev < 0) {
      return '';
    }
    if (this.state.mitmLoaded && !this.state.mitmCapturing) {
      return Strings.t(K.httpCapture) + ': ' + Strings.t(K.mitm) + ' ' + Strings.t(K.no);
    }
    return '';
  }

  private mitmMoreLabel(): string {
    if (this.rev < 0) {
      return '';
    }
    return this.state.mitmLoading ? '…' : Strings.t(K.more);
  }

  private mitmFacetKeys(): string[] {
    if (this.rev < 0) {
      return [];
    }
    return this.state.mitmStatusFacetKeys();
  }

  private mitmHasMore(): boolean {
    return this.rev >= 0 && this.state.mitmNext !== 0;
  }

  private mitmFacetLabel(k: string): string {
    const n = this.state.mitmStatusFacets[k];
    return k + ' ' + (n !== undefined ? n.toString() : '0');
  }

  private connEmptyHint(): string {
    if (this.rev < 0) {
      return '';
    }
    return this.store.coreState === 'connected' ? '' : Strings.t(K.connection) + ': ' + this.store.coreState;
  }

  private dnsEmptyText(): string {
    if (this.rev < 0) {
      return '';
    }
    return this.store.coreState === 'connected' ? Strings.t(K.noData) : Strings.t(K.connection) + ': ' + this.store.coreState;
  }

  // ---- row models ----------------------------------------------------------

  private connListRows(): RecordListRow[] {
    if (this.rev < 0) {
      return [];
    }
    const rows = this.connRows();
    const sort = this.state.connFilter.sort;
    const groupMinutes = sort === 'time_desc' || sort === 'time_asc';
    const out: RecordListRow[] = [];
    let lastKey = -1;
    for (let i = 0; i < rows.length; i++) {
      const r = rows[i];
      if (groupMinutes) {
        const mk = minuteKey(r.info.start);
        if (mk !== lastKey) {
          lastKey = mk;
          let count = 0;
          for (let j = i; j < rows.length && minuteKey(rows[j].info.start) === mk; j++) {
            count++;
          }
          const header = new RecordListRow();
          header.header = true;
          header.key = 'h:' + mk.toString() + ':' + i.toString() + ':' + count.toString();
          header.label = minuteLabel(r.info.start);
          header.count = count;
          out.push(header);
        }
      }
      const row = new RecordListRow();
      row.conn = r;
      const stamp = r.closedAt > 0 ? r.closedAt : this.lastSecond;
      row.key = 'c:' + r.info.id + ':' + r.info.start.toString() + ':' + r.status + ':' +
        r.info.upload.toString() + ':' + r.info.download.toString() + ':' + stamp.toString() + ':' +
        connIsFailed(r).toString();
      out.push(row);
    }
    return out;
  }

  private dnsListRows(): RecordListRow[] {
    const rows = this.dnsRows();
    const out: RecordListRow[] = [];
    let lastKey = -1;
    for (let i = 0; i < rows.length; i++) {
      const e = rows[i];
      const mk = minuteKey(e.time);
      if (mk !== lastKey && e.time > 0) {
        lastKey = mk;
        let count = 0;
        for (let j = i; j < rows.length && minuteKey(rows[j].time) === mk; j++) {
          count++;
        }
        const header = new RecordListRow();
        header.header = true;
        header.key = 'h:' + mk.toString() + ':' + i.toString() + ':' + count.toString();
        header.label = minuteLabel(e.time);
        header.count = count;
        out.push(header);
      }
      const row = new RecordListRow();
      row.dns = e;
      // DNS events are append-only. A new event must not invalidate the older visible rows.
      row.key = e.id > 0 ? 'd:' + e.id.toString() + ':' + e.time.toString() :
        'unknown:' + this.rev.toString() + ':' + i.toString();
      out.push(row);
    }
    return out;
  }

  private httpListRows(): RecordListRow[] {
    const rows = this.mitmRows();
    const out: RecordListRow[] = [];
    let lastKey = -1;
    for (let i = 0; i < rows.length; i++) {
      const ex = rows[i];
      const ms = rfc3339Millis(ex.start);
      if (ms > 0) {
        const mk = minuteKey(ms);
        if (mk !== lastKey) {
          lastKey = mk;
          let count = 0;
          for (let j = i; j < rows.length; j++) {
            const m2 = rfc3339Millis(rows[j].start);
            if (m2 > 0 && minuteKey(m2) === mk) {
              count++;
            } else if (m2 > 0) {
              break;
            }
          }
          const header = new RecordListRow();
          header.header = true;
          header.key = 'h:' + mk.toString() + ':' + i.toString() + ':' + count.toString();
          header.label = minuteLabel(ms);
          header.count = count;
          out.push(header);
        }
      }
      const row = new RecordListRow();
      row.exchange = ex;
      row.key = 'x:' + this.mitmRowKey(ex) + ':' + this.rev.toString();
      out.push(row);
    }
    return out;
  }

  private connDuration(r: ConnRecord): number {
    return r.closedAt > 0 ? r.closedAt - r.info.start : Date.now() - r.info.start;
  }

  private hostOf(r: ConnRecord): string {
    const info = r.info;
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

  private connWellLabel(r: ConnRecord): string {
    const p = r.info.process;
    if (p !== undefined && p.trim() !== '') {
      return initialOf(p);
    }
    return initialOf(this.hostOf(r));
  }

  private connStatusLabel(r: ConnRecord): string {
    if (r.status === 'active') {
      return Strings.t(K.connectionsActive);
    }
    if (connIsFailed(r)) {
      return Strings.t(K.connectionsFailed);
    }
    return Strings.t(K.connectionClosed);
  }

  private connStatusTone(r: ConnRecord): string {
    if (r.status === 'active') {
      return 'success';
    }
    return connIsFailed(r) ? 'error' : 'neutral';
  }

  private connSubLine(r: ConnRecord): string {
    const chain = connLastChain(r.info);
    let out = '';
    if (chain !== '') {
      out += chain + ' · ';
    }
    if (r.info.mitm) {
      out += 'MITM · ';
    }
    out += lifetimeText(this.connDuration(r));
    return out;
  }

  private connDetailLine(r: ConnRecord): string {
    const info = r.info;
    let out = info.network + ' · ' + info.inboundType + ' · ' + info.rule;
    if (info.rulePayload !== '') {
      out += ' · ' + info.rulePayload;
    }
    if (info.process !== undefined && info.process !== '') {
      out += ' · ' + info.process;
    }
    return out;
  }

  private httpStatusText(ex: MitmExchangeSummary): string {
    if (ex.pending) {
      return '…';
    }
    if (ex.status > 0) {
      return ex.status.toString();
    }
    if (ex.error !== '') {
      return Strings.t(K.connectionsFailed);
    }
    return '-';
  }

  private httpStatusColor(ex: MitmExchangeSummary): string {
    if (ex.error !== '' || ex.status >= 400) {
      return this.theme.colors.error;
    }
    if (ex.status > 0) {
      return httpStatusColor(this.theme, ex.status);
    }
    return this.theme.colors.onSurfaceVariant;
  }

  private httpMark(ex: MitmExchangeSummary): string {
    if (ex.answer !== '') {
      return ex.answer;
    }
    if (ex.rewritten) {
      return Strings.t(K.httpRewritten);
    }
    if (ex.kind !== '') {
      return ex.kind;
    }
    return '';
  }

  private dnsSummary(e: DnsEntry): string {
    if (this.dnsFailed(e)) {
      return e.timedOut ? Strings.t(K.timeout) : e.error !== '' ? e.error : e.rcode;
    }
    if (e.answers.length > 0) {
      return e.answers.join(', ');
    }
    return e.rcode !== '' ? e.rcode : '-';
  }

  private dnsDelayText(e: DnsEntry): string {
    if (e.delay <= 0) {
      return '-';
    }
    return Math.round(e.delay).toString() + ' ms';
  }

  // ---- builders: chips ----------------------------------------------------

  @Builder
  statusChipRow(options: FilterOption[], kind: string) {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(options, (opt: FilterOption) => {
          Button(opt.label + '  ' + this.statusCount(kind, opt.value).toString())
            .fontSize(this.theme.scaled(13))
            .fontWeight(opt.selected ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(opt.selected ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .height(36)
            .padding({ left: 14, right: 14 })
            .borderRadius(18)
            .backgroundColor(opt.selected ? this.theme.colors.primary : this.theme.colors.surface)
            .accessibilitySelected(opt.selected)
            .onClick(() => {
              if (kind === 'conn') {
                this.state.setConnStatus(opt.value);
              } else {
                this.state.setDnsStatus(opt.value);
              }
            })
        }, (opt: FilterOption) => opt.value + ':' + (opt.selected ? '1' : '0') + ':' + this.rev.toString())
      }
      .padding({ left: 14, right: 14 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .align(Alignment.Start)
  }

  @Builder
  caption(text: string) {
    Text(text)
      .fontSize(this.theme.scaled(12))
      .fontColor(this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .width('100%')
      .padding({ top: 10, bottom: 4 })
  }

  @Builder
  addConditionButton() {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph($r('sys.symbol.plus'))
        .fontSize(20)
        .fontColor([this.theme.colors.primary])
    }
    .accessibilityText(Strings.t(K.add) + ' ' + Strings.t(K.condition))
    .padding(0)
    .width(40)
    .height(40)
    .borderRadius(20)
    .backgroundColor(this.theme.colors.surface)
    .onClick(() => {
      this.condSheetOpen = true;
    })
  }

  @Builder
  refreshHttpButton() {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph($r('sys.symbol.arrow_clockwise'))
        .fontSize(20)
        .fontColor([this.theme.colors.primary])
    }
    .accessibilityText(Strings.t(K.reset) + ' HTTP')
    .padding(0)
    .width(40)
    .height(40)
    .borderRadius(20)
    .backgroundColor(this.theme.colors.surface)
    .onClick(() => {
      this.state.resetMitmList();
      this.state.refreshMitm().catch(() => {
        // lastError is set by the state
      });
    })
  }

  @Builder
  minuteHeader(label: string, count: number) {
    Row() {
      Text(label)
        .fontSize(this.theme.scaled(12))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
      Text('  ' + count.toString())
        .fontSize(this.theme.scaled(12))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
    }
    .width('100%')
    .padding({ left: 6, right: 6, top: 12, bottom: 6 })
    .alignItems(VerticalAlign.Center)
  }

  // ---- builders: connections segment --------------------------------------

  @Builder
  conditionChip(condition: ConnCondition, index: number) {
    Button({ type: ButtonType.Capsule }) {
      Row({ space: 6 }) {
        Text(this.conditionText(condition))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(1)
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(12)
          .fontColor([this.theme.colors.onSurfaceVariant])
          .flexShrink(0)
      }
      .constraintSize({ maxWidth: '100%' })
    }
    .accessibilityText(Strings.t(K.remove) + ' ' + this.conditionText(condition))
    .constraintSize({ maxWidth: '100%', minHeight: 36 })
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
    .margin({ right: 6, bottom: 6 })
    .backgroundColor(this.theme.colors.surfaceContainer)
    .onClick(() => {
      this.state.removeConnCondition(index);
    })
  }

  @Builder
  filterPanel() {
    Column() {
      this.caption(Strings.t(K.sort))
      ChoiceChips({
        options: this.connSortLabels(),
        values: this.connSortValues(),
        selected: this.state.connFilter.sort,
        onSelect: (v: string) => {
          this.state.setConnSort(v);
        }
      })
      if (this.facets().hosts.length > 1) {
        this.caption(Strings.t(K.host))
        ChoiceChips({
          options: this.facets().hosts,
          values: this.facets().hosts,
          selected: this.state.connFilter.host,
          onSelect: (v: string) => {
            this.state.setConnFacet('host', v);
          }
        })
      }
      if (this.facets().processes.length > 0) {
        this.caption(Strings.t(K.process))
        ChoiceChips({
          options: this.facets().processes,
          values: this.facets().processes,
          selected: this.state.connFilter.process,
          onSelect: (v: string) => {
            this.state.setConnFacet('process', v);
          }
        })
      }
      if (this.facets().rules.length > 1) {
        this.caption(Strings.t(K.rule))
        ChoiceChips({
          options: this.facets().rules,
          values: this.facets().rules,
          selected: this.state.connFilter.rule,
          onSelect: (v: string) => {
            this.state.setConnFacet('rule', v);
          }
        })
      }
      if (this.facets().chains.length > 1) {
        this.caption(Strings.t(K.connection))
        ChoiceChips({
          options: this.facets().chains,
          values: this.facets().chains,
          selected: this.state.connFilter.chain,
          onSelect: (v: string) => {
            this.state.setConnFacet('chain', v);
          }
        })
      }
      Row({ space: 8 }) {
        Button(Strings.t(K.condition) + (this.conditions().length > 0 ? ' (' + this.conditions().length.toString() + ')' : ''))
          .height(36)
          .fontSize(this.theme.scaled(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .borderRadius(16)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.condSheetOpen = true;
          })
        if (this.conditions().length > 0) {
          Text(this.conditionPreview())
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width('100%')
      .padding({ top: 8, bottom: 2 })
      .alignItems(VerticalAlign.Center)

      if (this.conditions().length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.conditions(), (c: ConnCondition, index: number) => {
            this.conditionChip(c, index)
          }, (c: ConnCondition, index: number) => 'f' + index.toString() + ':' + c.field + ':' + c.op + ':' + c.value)
        }
        .width('100%')
      }

      if (this.hasConnConditions()) {
        Button(Strings.t(K.clearText) + ' / ' + Strings.t(K.condition))
          .height(36)
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ top: 6, bottom: 6 })
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.state.clearConnConditions();
          })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 14, right: 14, top: 4, bottom: 6 })
  }

  // ---- builders: condition editor sheet -----------------------------------

  @Builder
  conditionSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.theme.colors.scrim)
        .onClick(() => {
          this.condSheetOpen = false;
        })
      Column() {
        Row() {
          Column()
            .width(36)
            .height(4)
            .borderRadius(2)
            .backgroundColor(this.theme.colors.outlineVariant)
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 10, bottom: 8 })

        Row() {
          Text(Strings.t(K.condition))
            .fontSize(this.theme.scaled(18))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .layoutWeight(1)
          Button(Strings.t(K.close))
            .height(36)
            .fontSize(this.theme.scaled(13))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 12, right: 8, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor(this.theme.colors.surfaceContainer)
            .onClick(() => {
              this.condSheetOpen = false;
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column() {
            Text(Strings.t(K.conditionTip))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ top: 8, bottom: 10 })

            Text(Strings.t(K.conditionField))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ bottom: 6 })
            ChoiceChips({
              options: this.condFieldLabels(),
              values: CONN_CONDITION_FIELDS,
              selected: this.condField,
              onSelect: (v: string) => {
                this.condField = v;
              }
            })
            ChoiceChips({
              options: this.condOpLabels(),
              values: CONN_CONDITION_OPS,
              selected: this.condOp,
              onSelect: (v: string) => {
                this.condOp = v;
              }
            })

            Row({ space: 8 }) {
              Row() {
                SearchField({
                  text: this.condValue,
                  placeholder: Strings.t(K.value),
                  onTextChange: (v: string) => {
                    this.condValue = v;
                  }
                })
              }
              .layoutWeight(1)
              Button(Strings.t(K.add))
                .height(40)
                .fontSize(this.theme.scaled(14))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onPrimary)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 16, right: 16, top: 11, bottom: 11 })
                .borderRadius(20)
                .backgroundColor(this.theme.colors.primary)
                .onClick(() => {
                  this.addCondition();
                })
            }
            .width('100%')
            .padding({ top: 8, bottom: 4 })
            .alignItems(VerticalAlign.Center)

            Text(this.conditionPreview())
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ bottom: 6 })

            if (this.conditions().length > 0) {
              Row() {
                Text(Strings.t(K.conditionRows))
                  .fontSize(this.theme.scaled(12))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .layoutWeight(1)
                Button(Strings.t(K.clearAll))
                  .height(36)
                  .fontSize(this.theme.scaled(12))
                  .fontColor(this.theme.colors.primary)
                  .fontFamily(this.theme.fontFamily)
                  .padding({ left: 10, right: 8, top: 4, bottom: 4 })
                  .backgroundColor(Color.Transparent)
                  .onClick(() => {
                    this.state.clearConditionRows();
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.conditions(), (c: ConnCondition, index: number) => {
                  this.conditionChip(c, index)
                }, (c: ConnCondition, index: number) => 's' + index.toString() + ':' + c.field + ':' + c.op + ':' + c.value)
              }
              .width('100%')
            }

            Text(Strings.t(K.filters))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ top: 12, bottom: 6 })

            Row({ space: 8 }) {
              Row() {
                SearchField({
                  text: this.presetName,
                  placeholder: Strings.t(K.nameKey),
                  onTextChange: (v: string) => {
                    this.presetName = v;
                  }
                })
              }
              .layoutWeight(1)
              Button(Strings.t(K.save))
                .height(40)
                .fontSize(this.theme.scaled(13))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.primary)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 14, right: 14, top: 11, bottom: 11 })
                .borderRadius(20)
                .backgroundColor(this.theme.colors.surfaceContainer)
                .onClick(() => {
                  const n = this.presetName.trim();
                  if (n !== '') {
                    this.state.saveConnPreset(n);
                    this.presetName = '';
                  }
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (this.presets().length > 0) {
              ForEach(this.presets(), (p: ConnFilterPreset, index: number) => {
                Row({ space: 8 }) {
                  Button({ type: ButtonType.Normal }) {
                    Text(p.name)
                      .fontSize(this.theme.scaled(14))
                      .fontColor(this.theme.colors.onSurface)
                      .fontFamily(this.theme.fontFamily)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .textAlign(TextAlign.Start)
                      .width('100%')
                  }
                  .accessibilityText(Strings.t(K.applyNow) + ' ' + p.name)
                  .layoutWeight(1)
                  .height(40)
                  .padding(0)
                  .backgroundColor(Color.Transparent)
                  .onClick(() => {
                      this.state.applyConnPreset(index);
                    })
                  Button(Strings.t(K.delete))
                    .height(36)
                    .fontSize(this.theme.scaled(12))
                    .fontColor(this.theme.colors.error)
                    .fontFamily(this.theme.fontFamily)
                    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                    .borderRadius(12)
                    .backgroundColor(toneBg(this.theme, 'error'))
                    .accessibilityText(Strings.t(K.delete) + ' ' + p.name)
                    .onClick(() => {
                      this.state.deleteConnPreset(index);
                    })
                }
                .width('100%')
                .padding({ top: 4, bottom: 4 })
                .alignItems(VerticalAlign.Center)
              }, (p: ConnFilterPreset, index: number) => 'p' + index.toString() + ':' + p.name + ':' + this.rev.toString())
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Auto)
        .padding({ left: 16, right: 16, bottom: 16 })
      }
      .width('100%')
      .height('82%')
      .backgroundColor(this.theme.colors.background)
      .borderRadius({ topLeft: 24, topRight: 24 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  connRow(r: ConnRecord) {
    Row({ space: 10 }) {
      Stack({ alignContent: Alignment.BottomEnd }) {
        RecordWell({ label: this.connWellLabel(r), wellSize: 40 })
        if (r.status === 'active') {
          Column()
            .width(10)
            .height(10)
            .borderRadius(5)
            .backgroundColor(this.theme.colors.success)
            .border({ width: 2, color: this.theme.colors.surface })
        }
      }
      .width(42)
      .height(42)

      Column({ space: 4 }) {
        Text(hostPort(this.hostOf(r), r.info.destinationPort))
          .fontSize(this.theme.scaled(14))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Row({ space: 6 }) {
          ToneLabel({ label: this.connStatusLabel(r), tone: this.connStatusTone(r) })
          Text(this.connSubLine(r))
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text(this.connDetailLine(r))
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Column({ space: 2 }) {
        Text(formatBytes(r.info.upload + r.info.download))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
        Text('↑ ' + formatBytes(r.info.upload))
          .fontSize(this.theme.scaled(10))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
        Text('↓ ' + formatBytes(r.info.download))
          .fontSize(this.theme.scaled(10))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.End)

      if (r.status === 'active') {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.xmark'))
            .fontSize(16)
            .fontColor([this.theme.colors.error])
        }
        .accessibilityText(Strings.t(K.closeConnection))
        .padding(0)
        .width(36)
        .height(36)
        .backgroundColor(toneBg(this.theme, 'error'))
        .onClick(() => {
          this.state.closeConnection(r.info.id).catch(() => {
            // lastError is set by the state
          });
        })
      }
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 10, bottom: 10 })
    .margin({ bottom: 6 })
    .borderRadius(18)
    .backgroundColor(this.theme.colors.surface)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.state.selectConnection(r.info.id);
    })
  }

  @Builder
  connectionsSegment() {
    Column() {
      this.statusChipRow(this.connStatusOptions(), 'conn')

      Row({ space: 8 }) {
        Row() {
          SearchField({
            text: this.connQueryText(),
            placeholder: Strings.t(K.search),
            onTextChange: (v: string) => {
              this.state.setConnQuery(v);
            }
          })
        }
        .layoutWeight(1)
        this.addConditionButton()
        Button(Strings.t(K.filter))
          .height(40)
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.filterOpen ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 14, right: 14, top: 11, bottom: 11 })
          .borderRadius(20)
          .backgroundColor(this.filterOpen ? this.theme.colors.primary : this.theme.colors.surface)
          .accessibilitySelected(this.filterOpen)
          .onClick(() => {
            this.filterOpen = !this.filterOpen;
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      if (this.totals().active > 0) {
        Row() {
          Button(Strings.t(K.closeActiveConnections))
            .height(36)
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(16)
            .backgroundColor(toneBg(this.theme, 'error'))
            .onClick(() => {
              this.state.closeVisibleActive().catch(() => {
                // lastError is set by the state
              });
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 2, bottom: 2 })
      }

      if (this.filterOpen) {
        Scroll() {
          this.filterPanel()
        }
        .constraintSize({ maxHeight: 280 })
        .scrollBar(BarState.Auto)
        .width('100%')
      }

      Text(this.connHeaderText())
        .fontSize(this.theme.scaled(11))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: 4 })

      if (!this.hasRows) {
        EmptyHint({
          title: Strings.t(K.noData),
          description: this.connEmptyHint(),
          icon: $r('app.media.ic_requests')
        })
      } else {
        List() {
          LazyForEach(this.connections, (row: RecordListRow) => {
            ListItem() {
              if (row.header) {
                this.minuteHeader(row.label, row.count)
              } else if (row.conn !== null) {
                this.connRow(row.conn as ConnRecord)
              }
            }
          }, (row: RecordListRow) => row.key)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 14, right: 14, bottom: 16 })
        .scrollBar(BarState.Auto)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  // ---- builders: HTTP segment ---------------------------------------------

  @Builder
  exchangeRow(ex: MitmExchangeSummary) {
    Row({ space: 10 }) {
      RecordWell({ label: ex.method !== '' ? ex.method : '?', wellSize: 40 })

      Column({ space: 4 }) {
        Text(ex.path !== '' ? ex.path : ex.url)
          .fontSize(this.theme.scaled(14))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Row({ space: 6 }) {
          Text(ex.host)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          ToneLabel({ label: millisText(ex.duration), tone: 'neutral' })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.httpMark(ex) !== '' || ex.error !== '') {
          Row({ space: 6 }) {
            if (ex.error !== '') {
              ToneLabel({ label: ex.error, tone: 'error' })
            }
            if (this.httpMark(ex) !== '') {
              ToneLabel({ label: this.httpMark(ex), tone: 'warning' })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Column({ space: 2 }) {
        Text(this.httpStatusText(ex))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.httpStatusColor(ex))
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
        Text(ex.pending ? '—' : formatBytes(ex.responseSize))
          .fontSize(this.theme.scaled(10))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .padding({ left: 10, right: 12, top: 10, bottom: 10 })
    .margin({ bottom: 6 })
    .borderRadius(18)
    .backgroundColor(this.theme.colors.surface)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.state.openExchange(ex.id).catch(() => {
        // exchange overlay shows the error
      });
    })
  }

  private captureState(_rev: number): MitmState {
    return ensureMitmState();
  }

  private async editCapture(on: boolean, limit: number): Promise<void> {
    const state = this.captureState(this.rev);
    const ok = limit > 0 ? await state.setCaptureEntries(limit) : await state.setOption('capture', on);
    if (!ok) {
      this.getUIContext().showAlertDialog({ message: state.message || Strings.t(K.httpCapture) });
    }
    this.rev++;
    this.state.refreshMitm();
  }

  @Builder
  httpSegment() {
    Column() {
      Row({ space: 8 }) {
        Text(Strings.t(K.httpCapture)).layoutWeight(1).fontColor(this.theme.colors.onSurface)
        Select([{ value: '500' }, { value: '1000' }, { value: '2000' }, { value: '5000' },
          { value: '10000' }, { value: '20000' }])
          .value(this.captureState(this.rev).prefs.captureEntries.toString())
          .accessibilityText(Strings.current() === 'zh' ? '抓取条数上限' : 'Capture limit')
          .onSelect((_index: number, value: string) => { this.editCapture(false, Number(value)); })
        Toggle({ type: ToggleType.Switch, isOn: this.captureState(this.rev).prefs.capture })
          .onChange((on: boolean) => { this.editCapture(on, 0); })
      }.width('100%').padding({ left: 14, right: 14 }).enabled(this.captureState(this.rev).busy === '')
      Row({ space: 8 }) {
        Row() {
          SearchField({
            text: this.mitmTextValue(),
            placeholder: Strings.t(K.search) + ' URL / host',
            onTextChange: (v: string) => {
              this.state.setMitmText(v);
            }
          })
        }
        .layoutWeight(1)
        this.refreshHttpButton()
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      if (this.mitmFacetKeys().length > 0) {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.mitmFacetKeys(), (k: string) => {
              Button(this.mitmFacetLabel(k))
                .height(36)
                .fontSize(this.theme.scaled(12))
                .fontWeight(this.state.mitmStatus === k ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.state.mitmStatus === k ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                .borderRadius(16)
                .backgroundColor(this.state.mitmStatus === k ? this.theme.colors.primary : this.theme.colors.surface)
                .accessibilitySelected(this.state.mitmStatus === k)
                .onClick(() => {
                  this.state.setMitmStatus(k);
                })
            }, (k: string) => k + ':' + (this.state.mitmStatus === k ? '1' : '0') + ':' +
              (this.state.mitmStatusFacets[k] !== undefined ? this.state.mitmStatusFacets[k].toString() : '0') + ':' +
              this.rev.toString())
          }
          .padding({ left: 14, right: 14 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .padding({ top: 2, bottom: 2 })
      }

      Text(this.mitmHeaderText())
        .fontSize(this.theme.scaled(11))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .padding({ left: 16, right: 16, top: 6, bottom: 4 })

      if (this.mitmHintText() !== '') {
        Row() {
          NoticeBanner({ text: this.mitmHintText(), tone: 'warning' })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 2, bottom: 4 })
      }

      if (!this.hasRows) {
        EmptyHint({
          title: this.mitmEmptyText(),
          description: this.mitmHintText(),
          icon: $r('app.media.ic_requests')
        })
      } else {
        List() {
          LazyForEach(this.exchanges, (row: RecordListRow) => {
            ListItem() {
              if (row.header) {
                this.minuteHeader(row.label, row.count)
              } else if (row.exchange !== null) {
                this.exchangeRow(row.exchange as MitmExchangeSummary)
              }
            }
          }, (row: RecordListRow) => row.key)
          if (this.mitmHasMore()) {
            ListItem() {
              Row() {
                Button(this.mitmMoreLabel())
                  .height(40)
                  .fontSize(this.theme.scaled(13))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.primary)
                  .fontFamily(this.theme.fontFamily)
                  .padding({ left: 18, right: 18, top: 10, bottom: 10 })
                  .borderRadius(20)
                  .backgroundColor(this.theme.colors.surface)
                  .onClick(() => {
                    this.state.loadMoreMitm().catch(() => {
                      // lastError is set by the state
                    });
                  })
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding({ top: 4, bottom: 8 })
            }
          }
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 14, right: 14, bottom: 16 })
        .scrollBar(BarState.Auto)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  // ---- builders: DNS segment ----------------------------------------------

  @Builder
  dnsRow(e: DnsEntry) {
    Row({ space: 10 }) {
      RecordWell({ label: e.type !== '' ? e.type : 'DNS', wellSize: 40 })

      Column({ space: 4 }) {
        Text(e.domain)
          .fontSize(this.theme.scaled(14))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Row({ space: 6 }) {
          Text(this.dnsSummary(e))
            .fontSize(this.theme.scaled(12))
            .fontColor(this.dnsFailed(e) ? this.theme.colors.error : this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (e.cached) {
            ToneLabel({ label: Strings.t(K.cache), tone: 'neutral' })
          }
          if (this.dnsFailed(e)) {
            ToneLabel({ label: Strings.t(K.connectionsFailed), tone: 'error' })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (e.initiator !== '' || e.upstream !== '') {
          Text((e.initiator !== '' ? e.initiator : '-') + (e.upstream !== '' ? ' · ' + e.upstream : ''))
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Column({ space: 2 }) {
        Text(this.dnsDelayText(e))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
        Text(clockHms(e.time))
          .fontSize(this.theme.scaled(10))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .padding({ left: 10, right: 12, top: 10, bottom: 10 })
    .margin({ bottom: 6 })
    .borderRadius(18)
    .backgroundColor(this.theme.colors.surface)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.state.selectDns(e.id);
    })
  }

  @Builder
  dnsSegment() {
    Column() {
      this.statusChipRow(this.dnsStatusOptions(), 'dns')

      Row({ space: 8 }) {
        Row() {
          SearchField({
            text: this.dnsQueryText(),
            placeholder: Strings.t(K.search),
            onTextChange: (v: string) => {
              this.state.setDnsQuery(v);
            }
          })
        }
        .layoutWeight(1)
        Button(Strings.t(K.dnsQueries))
          .height(40)
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onPrimary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 12, right: 12, top: 11, bottom: 11 })
          .borderRadius(20)
          .backgroundColor(this.theme.colors.primary)
          .onClick(() => {
            const name = this.state.dnsQuery.trim();
            if (name !== '') {
              this.manualDnsName = name;
            }
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      Row({ space: 8 }) {
        Button({ type: ButtonType.Capsule }) {
          Row({ space: 6 }) {
            Text(Strings.t(K.fakeIpMapping))
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.primary)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .flexShrink(1)
            SymbolGlyph($r('sys.symbol.arrow_counterclockwise'))
              .fontSize(14)
              .fontColor([this.theme.colors.primary])
              .flexShrink(0)
          }
        }
        .accessibilityText(Strings.t(K.clearText) + ' ' + Strings.t(K.fakeIpMapping))
        .padding({ left: 12, right: 12 })
        .height(36)
        .flexShrink(1)
        .backgroundColor(this.theme.colors.surface)
        .onClick(() => {
          this.state.flushFakeIp().catch(() => {
            // lastError is set by the state
          });
        })
        Button(Strings.t(K.clearDnsCache))
          .height(36)
          .fontSize(this.theme.scaled(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .borderRadius(16)
          .backgroundColor(this.theme.colors.surface)
          .flexShrink(1)
          .onClick(() => {
            this.state.clearDnsCache().catch(() => {
              // lastError is set by the state
            });
          })
        Blank()
        Text(this.dnsCountText())
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 2, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      if (!this.hasRows) {
        EmptyHint({
          title: this.dnsEmptyText(),
          description: '',
          icon: $r('app.media.ic_search')
        })
      } else {
        List() {
          LazyForEach(this.queries, (row: RecordListRow) => {
            ListItem() {
              if (row.header) {
                this.minuteHeader(row.label, row.count)
              } else if (row.dns !== null) {
                this.dnsRow(row.dns as DnsEntry)
              }
            }
          }, (row: RecordListRow) => row.key)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 14, right: 14, bottom: 16 })
        .scrollBar(BarState.Auto)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  // ---- root ---------------------------------------------------------------

  build() {
    Stack() {
      Column() {
        if (this.rev >= 0) {
          Row({ space: 8 }) {
            Row() {
              SegmentedControl({
                options: this.segmentLabels(),
                values: this.segmentValues(),
                selected: this.segment,
                onSelect: (v: string) => {
                  this.onSegment(v);
                }
              })
            }
            .layoutWeight(1)
            Button(Strings.t(K.memoryInfo))
              .height(40)
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .padding({ left: 12, right: 12, top: 11, bottom: 11 })
              .borderRadius(20)
              .backgroundColor(this.theme.colors.surface)
              .onClick(() => {
                this.showMemory = true;
                this.syncActivity();
              })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 10, bottom: 6 })
          .alignItems(VerticalAlign.Center)

          if (this.lastErrorText() !== '') {
            Row() {
              NoticeBanner({ text: this.lastErrorText(), tone: 'error' })
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 2, bottom: 2 })
          }
          if (this.noticeText() !== '') {
            Row() {
              NoticeBanner({ text: this.noticeText(), tone: 'success' })
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 2, bottom: 2 })
          }

          if (this.segment === SEGMENT_CONNECTIONS) {
            this.connectionsSegment()
          } else if (this.segment === SEGMENT_HTTP) {
            this.httpSegment()
          } else {
            this.dnsSegment()
          }
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.theme.colors.background)

      if (this.rev >= 0 && this.segment === SEGMENT_CONNECTIONS && this.state.selectedConnId !== '') {
        ConnectionDetail({ rev: this.rev })
      }
      if (this.rev >= 0 && this.state.exchangeId !== 0) {
        ExchangeDetail({ rev: this.rev })
      }
      if (this.rev >= 0 && this.segment === SEGMENT_DNS && this.state.selectedDnsId >= 0) {
        DnsDetail({
          rev: this.rev,
          entryId: this.state.selectedDnsId,
          onClose: () => {
            this.state.clearDnsSelection();
          }
        })
      }
      if (this.rev >= 0 && this.manualDnsName !== '') {
        DnsDetail({
          rev: this.rev,
          entryId: -1,
          domain: this.manualDnsName,
          onClose: () => {
            this.manualDnsName = '';
            this.refreshView();
          }
        })
      }
      if (this.showMemory) {
        MemoryDetailPage({
          showHeader: true,
          onClose: () => {
            this.showMemory = false;
            this.syncActivity();
          }
        })
      }
      if (this.condSheetOpen) {
        this.conditionSheet()
      }
    }
    .width('100%')
    .height('100%')
    .onVisibleAreaChange([0], (visible: boolean, ratio: number) => {
      const next: boolean = visible && ratio > 0;
      if (this.areaVisible !== next) {
        this.areaVisible = next;
        this.syncActivity();
      }
    })
  }
}
