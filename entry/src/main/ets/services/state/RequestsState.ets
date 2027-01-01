/**
 * WS5 Requests state — connections run log, DNS entries, MITM exchanges,
 * selections and filters. Attaches through AppStore.registerFeature (§6.2)
 * and re-renders the views through FeatureHost.requestRender().
 *
 * Streams:
 *  - connection.watch: consumed via ConcordCore.onConnections (snapshot + deltas)
 *    and folded into a run log of ConnRecord (open + closed, newest first).
 *  - dns.watch: consumed via ConcordCore.onDns; the remote subscription is
 *    reconciled from foreground + page + segment visibility and unsubscribed
 *    as soon as any of them stops being true (async open replies are fenced).
 *  - log.watch: LogsView owns the level chip (RequestsApi.watchLogs).
 *
 * RPCs go through services/RequestsApi.ets.
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { AppStore } from '../AppStore';
import {
  ConnectionDelta,
  ConnectionInfo,
  ConnectionSnapshot,
  DnsEntry,
  RouteStamp,
  RuleEntry
} from '../models/CoreModels';
import {
  ConnCondition,
  ConnFacets,
  ConnFilter,
  ConnFilterPreset,
  ConnRecord,
  ConnTotals,
  DnsQueryResult,
  MAX_CONN_PRESETS,
  MitmExchangeDetail,
  MitmExchangeSummary,
  MitmQueryAnswer,
  MitmQueryFilter,
  applyConnDelta,
  applyConnSnapshot,
  buildConnFacets,
  cloneConnFilter,
  connTotals,
  emptyConnFilter,
  emptyMitmFilter,
  filterConnRecords,
  parseConnPresets,
  serializeConnPresets
} from '../models/RequestsModels';
import { RequestsApi, requestsErrorText } from '../RequestsApi';
import { FeatureHost, FeatureState } from './FeatureState';

export const MAX_DNS_ENTRIES: number = 500;
/** Bounded raw background connection events buffered before foreground projection. */
export const MAX_BG_CONN_EVENTS: number = 256;

interface BackgroundConnEvent {
  snapshot: ConnectionInfo[] | null;
  delta: ConnectionDelta | null;
}

export class RequestsState extends FeatureState {
  readonly key: string = 'requests';

  private static instance: RequestsState | null = null;

  /** Registers this feature with AppStore once and returns the singleton. */
  static get(): RequestsState {
    if (RequestsState.instance === null) {
      RequestsState.instance = new RequestsState();
      AppStore.get().registerFeature(RequestsState.instance);
    }
    return RequestsState.instance;
  }

  private offDns: (() => void) | null = null;
  private offConnections: (() => void) | null = null;
  private host: FeatureHost | null = null;
  private renderTimer: number = -1;
  private foreground: boolean = true;
  private activePages: number = 0;
  private connAttached: boolean = false;
  private dnsAttached: boolean = false;
  private bgConnEvents: BackgroundConnEvent[] = [];
  private session: number = 0;
  private dnsId: number = 0;
  private dnsSegmentVisible: boolean = false;
  private dnsApplied: boolean = false;
  private dnsRemote: boolean = false;
  private dnsOpening: boolean = false;
  private dnsAttempt: number = 0;
  private queryId: number = 0;
  private detailId: number = 0;
  private facets: ConnFacets | null = null;
  private totals: ConnTotals | null = null;

  // ---- connections --------------------------------------------------------
  records: ConnRecord[] = [];
  connFilter: ConnFilter = emptyConnFilter();
  selectedConnId: string = '';
  /** Saved connection filter presets (filesDir/requests_filters.json). */
  connPresets: ConnFilterPreset[] = [];
  private presetsLoaded: boolean = false;

  // ---- rule lookup (connection detail) -----------------------------------
  rules: RuleEntry[] = [];
  rulesLoaded: boolean = false;

  // ---- DNS ----------------------------------------------------------------
  dns: DnsEntry[] = [];
  dnsQuery: string = '';
  dnsStatus: string = 'all';
  selectedDnsId: number = -1;
  /** dns.query {name, qtype?} result shown by DnsDetail. */
  dnsQueryLoading: boolean = false;
  dnsQueryError: string = '';
  dnsQueryResult: DnsQueryResult | null = null;

  // ---- MITM exchanges -----------------------------------------------------
  mitmExchanges: MitmExchangeSummary[] = [];
  mitmCapturing: boolean = false;
  mitmLoaded: boolean = false;
  mitmLoading: boolean = false;
  mitmNext: number = 0;
  mitmHeld: number = 0;
  mitmMatched: number = 0;
  mitmMedianDuration: number = -1;
  mitmText: string = '';
  /** Picked status-class facet ('1xx'..'5xx', '' = any) + counts from mitm.query facets. */
  mitmStatus: string = '';
  mitmStatusFacets: Record<string, number> = {};
  /** True once load-more appended a page: polls then merge instead of replacing. */
  mitmPaged: boolean = false;

  // ---- exchange detail ----------------------------------------------------
  exchangeId: number = 0;
  exchangeDetail: MitmExchangeDetail | null = null;
  exchangeLoading: boolean = false;
  exchangeError: string = '';
  bodyResponse: boolean = false;
  bodyText: string = '';
  bodyLoaded: boolean = false;
  bodyLoading: boolean = false;
  bodyTruncated: boolean = false;
  bodyError: string = '';

  // ---- connection detail HTTP tab -----------------------------------------
  connExchanges: MitmExchangeSummary[] = [];
  connExchangesFor: string = '';
  connExchangesLoading: boolean = false;
  connExchangesCapturing: boolean = false;
  connExchangesLoaded: boolean = false;

  /** Last error shown by the Requests screens ('' = none). */
  lastError: string = '';
  /** Transient confirmation text (e.g. "DNS cache cleared"); '' = none. */
  notice: string = '';

  // ---- FeatureState -------------------------------------------------------

  attach(host: FeatureHost): void {
    this.host = host;
    this.syncListeners();
  }

  /** True while at least one Requests screen is mounted and the app is foreground. */
  private isActive(): boolean {
    return this.host !== null && this.foreground && this.activePages > 0;
  }

  /**
   * Connection deltas stay subscribed while a Requests page is retained, even
   * in the background, but are buffered raw (bounded) instead of converted
   * into the full run-log table. DNS remains foreground/visibility gated.
   */
  private syncListeners(): void {
    this.syncConnectionsListener();
    this.syncDnsListener();
  }

  private syncConnectionsListener(): void {
    const host = this.host;
    if (host === null || this.activePages <= 0) {
      this.detachConnectionsListener();
      this.bgConnEvents = [];
      return;
    }
    if (this.connAttached) {
      return;
    }
    this.connAttached = true;
    this.offConnections = host.core.onConnections((snapshot: ConnectionInfo[] | null, delta: ConnectionDelta | null) => {
      if (this.host !== host || this.activePages <= 0) {
        return;
      }
      if (this.isActive()) {
        this.onConnections(snapshot, delta);
      } else {
        this.bufferBackgroundConnections(snapshot, delta);
      }
    });
  }

  private syncDnsListener(): void {
    const host = this.host;
    if (host === null || !this.isActive()) {
      this.detachDnsListener();
      return;
    }
    if (this.dnsAttached) {
      return;
    }
    this.dnsAttached = true;
    this.offDns = host.core.onDns((entry: DnsEntry) => {
      if (this.host === host && this.isActive()) {
        this.onDnsEntry(entry);
      }
    });
  }

  private detachConnectionsListener(): void {
    this.offConnections?.();
    this.offConnections = null;
    this.connAttached = false;
  }

  private detachDnsListener(): void {
    this.offDns?.();
    this.offDns = null;
    this.dnsAttached = false;
  }

  private detachListeners(): void {
    this.detachConnectionsListener();
    this.detachDnsListener();
  }

  private bufferBackgroundConnections(snapshot: ConnectionInfo[] | null,
    delta: ConnectionDelta | null): void {
    if (snapshot === null && delta === null) {
      return;
    }
    if (this.bgConnEvents.length >= MAX_BG_CONN_EVENTS) {
      this.bgConnEvents.shift();
    }
    this.bgConnEvents.push({ snapshot: snapshot, delta: delta });
  }

  /** Applies buffered raw background events once on return to foreground. */
  private flushBackgroundConnections(): void {
    if (this.bgConnEvents.length === 0) {
      return;
    }
    const pending = this.bgConnEvents;
    this.bgConnEvents = [];
    for (const event of pending) {
      if (event.snapshot !== null) {
        const snap: ConnectionSnapshot = { connections: event.snapshot };
        this.records = applyConnSnapshot(this.records, snap);
      }
      if (event.delta !== null) {
        this.records = applyConnDelta(this.records, event.delta);
      }
    }
    this.facets = null;
    this.totals = null;
  }

  /**
   * Reconciles the run log with AppStore's always-on connection snapshot when
   * a Requests screen opens again. Previously active records missing from the
   * snapshot are marked closed; currently active connections are refreshed.
   */
  private refreshFromStore(): void {
    if (this.host === null) {
      return;
    }
    const store: AppStore = AppStore.get();
    const infos: ConnectionInfo[] | undefined = store.connectionInfos;
    if (infos === undefined || !Array.isArray(infos)) {
      return;
    }
    const snap: ConnectionSnapshot = { connections: infos.slice() };
    this.records = applyConnSnapshot(this.records, snap);
    this.facets = null;
    this.totals = null;
  }

  /** A RequestsView or detail route mounted; attaches sinks on the first page. */
  retainPage(): void {
    this.activePages++;
    if (this.activePages === 1) {
      this.syncListeners();
      this.refreshFromStore();
      this.renderNow();
    }
    this.refreshDnsWant();
  }

  /** Last Requests page left; stop background accumulation/redraw until re-entered. */
  releasePage(): void {
    if (this.activePages <= 0) {
      return;
    }
    this.activePages--;
    if (this.activePages === 0) {
      this.cancelRender();
      this.detachListeners();
      this.bgConnEvents = [];
      this.refreshDnsWant();
    }
  }

  onCoreConnected(): void {
    this.lastError = '';
    this.rulesLoaded = false;
    this.syncListeners();
    this.ensureDnsWatchOpen();
  }

  onCoreDisconnected(): void {
    this.session++;
    this.dnsId++;
    this.dnsQueryLoading = false;
    this.queryId++;
    this.detailId++;
    this.connExchangesLoaded = false;
    this.mitmLoading = false;
    this.exchangeLoading = false;
    this.bodyLoading = false;
    this.connExchangesLoading = false;
    this.dnsAttempt++;
    this.dnsOpening = false;
    this.dnsApplied = false;
    this.cancelRender();
    this.detachListeners();
  }

  dispose(): void {
    this.activePages = 0;
    this.cancelRender();
    this.detachListeners();
    this.bgConnEvents = [];
    this.dnsSegmentVisible = false;
    this.refreshDnsWant();
    this.onCoreDisconnected();
    this.host = null;
    if (RequestsState.instance === this) {
      RequestsState.instance = null;
    }
  }

  onForegroundChanged(active: boolean): void {
    this.foreground = active;
    if (!active) {
      this.cancelRender();
      this.syncListeners();
    } else if (this.isActive()) {
      this.syncListeners();
      // Replay raw short-connection history first, then reconcile the active
      // snapshot from AppStore so closed records survive background hand-over.
      this.flushBackgroundConnections();
      this.refreshFromStore();
      this.renderNow();
    } else {
      this.syncListeners();
    }
    this.refreshDnsWant();
  }

  private cancelRender(): void {
    if (this.renderTimer >= 0) {
      clearTimeout(this.renderTimer);
      this.renderTimer = -1;
    }
  }

  private render(): void {
    if (!this.isActive() || this.renderTimer >= 0) {
      return;
    }
    this.renderTimer = setTimeout(() => {
      this.renderTimer = -1;
      this.renderNow();
    }, 60);
  }

  private renderNow(): void {
    this.cancelRender();
    if (this.isActive() && this.host !== null) {
      this.host.requestRender('requests');
    }
  }

  // ---- stream handlers ----------------------------------------------------

  private onConnections(snapshot: ConnectionInfo[] | null, delta: ConnectionDelta | null): void {
    this.facets = null;
    this.totals = null;
    if (snapshot !== null) {
      const snap: ConnectionSnapshot = { connections: snapshot };
      this.records = applyConnSnapshot(this.records, snap);
    }
    if (delta !== null) {
      this.records = applyConnDelta(this.records, delta);
    }
    this.render();
  }

  private onDnsEntry(entry: DnsEntry): void {
    this.dns.unshift(entry);
    if (this.dns.length > MAX_DNS_ENTRIES) {
      this.dns.splice(MAX_DNS_ENTRIES);
    }
    this.render();
  }

  // ---- connection selectors ------------------------------------------------

  connRows(): ConnRecord[] {
    return filterConnRecords(this.records, this.connFilter);
  }

  connFacetsAll(): ConnFacets {
    if (this.facets === null) {
      this.facets = buildConnFacets(this.records);
    }
    return this.facets;
  }

  connTotalsAll(): ConnTotals {
    if (this.totals === null) {
      this.totals = connTotals(this.records);
    }
    return this.totals;
  }

  recordById(id: string): ConnRecord | null {
    for (const rec of this.records) {
      if (rec.info.id === id) {
        return rec;
      }
    }
    return null;
  }

  ruleEntryAt(index: number | undefined): RuleEntry | null {
    if (index === undefined || index < 0 || index >= this.rules.length) {
      return null;
    }
    return this.rules[index];
  }

  // ---- connection filter setters ------------------------------------------

  setConnStatus(status: string): void {
    this.connFilter.status = status;
    this.renderNow();
  }

  setConnQuery(query: string): void {
    this.connFilter.query = query;
    this.renderNow();
  }

  setConnSort(sort: string): void {
    this.connFilter.sort = sort;
    this.renderNow();
  }

  setConnFacet(kind: string, value: string): void {
    if (kind === 'host') {
      this.connFilter.host = this.connFilter.host === value ? '' : value;
    } else if (kind === 'process') {
      this.connFilter.process = this.connFilter.process === value ? '' : value;
    } else if (kind === 'rule') {
      this.connFilter.rule = this.connFilter.rule === value ? '' : value;
    } else if (kind === 'chain') {
      this.connFilter.chain = this.connFilter.chain === value ? '' : value;
    }
    this.renderNow();
  }

  clearConnFilter(): void {
    this.connFilter = emptyConnFilter();
    this.renderNow();
  }

  /** Resets everything but sort (sort is a view preference). */
  clearConnConditions(): void {
    const sort = this.connFilter.sort;
    this.connFilter = emptyConnFilter();
    this.connFilter.sort = sort;
    this.renderNow();
  }

  // ---- connection filter conditions (FlClash connection_conditions.dart) ---

  /** Adds a condition row (field/op/value) to the active filter. */
  addConnCondition(field: string, op: string, value: string): void {
    const v = value.trim();
    if (field === '' || v === '') {
      return;
    }
    this.connFilter.conditions.push({ field: field, op: op, value: v });
    this.renderNow();
  }

  removeConnCondition(index: number): void {
    if (index < 0 || index >= this.connFilter.conditions.length) {
      return;
    }
    this.connFilter.conditions.splice(index, 1);
    this.renderNow();
  }

  /** Empties only the condition rows (facets and status stay). */
  clearConditionRows(): void {
    this.connFilter.conditions = [];
    this.renderNow();
  }

  /** Current condition rows (copy-safe view for the sheet). */
  connConditions(): ConnCondition[] {
    return this.connFilter.conditions;
  }

  // ---- saved filter presets ------------------------------------------------

  private presetsPath(): string {
    return this.host !== null ? this.host.filesDir + '/requests_filters.json' : '';
  }

  private loadPresets(): void {
    if (this.presetsLoaded) {
      return;
    }
    const path = this.presetsPath();
    if (path === '') {
      return;
    }
    this.presetsLoaded = true;
    try {
      if (!fs.accessSync(path)) {
        return;
      }
      this.connPresets = parseConnPresets(fs.readTextSync(path));
    } catch (err) {
      this.connPresets = [];
    }
  }

  private persistPresets(): void {
    const path = this.presetsPath();
    if (path === '') {
      return;
    }
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      try {
        fs.writeSync(file.fd, serializeConnPresets(this.connPresets));
      } finally {
        fs.closeSync(file);
      }
    } catch (err) {
      // best effort: preset list stays in memory
    }
  }

  /** Presets as currently loaded (lazy read from disk on first access). */
  presets(): ConnFilterPreset[] {
    this.loadPresets();
    return this.connPresets;
  }

  /** Saves the whole current filter (facets + status + query + conditions) under `name`. */
  saveConnPreset(name: string): void {
    this.loadPresets();
    const trimmed = name.trim();
    if (trimmed === '') {
      return;
    }
    const filter = cloneConnFilter(this.connFilter);
    filter.sort = '';
    let replaced = false;
    for (const p of this.connPresets) {
      if (p.name === trimmed) {
        p.filter = filter;
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      if (this.connPresets.length >= MAX_CONN_PRESETS) {
        this.connPresets.shift();
      }
      this.connPresets.push({ name: trimmed, filter: filter });
    }
    this.persistPresets();
    this.renderNow();
  }

  /** Applies a saved preset; the current sort (view preference) is kept. */
  applyConnPreset(index: number): void {
    this.loadPresets();
    if (index < 0 || index >= this.connPresets.length) {
      return;
    }
    const sort = this.connFilter.sort;
    const next = cloneConnFilter(this.connPresets[index].filter);
    next.sort = sort === '' ? 'time_desc' : sort;
    this.connFilter = next;
    this.renderNow();
  }

  deleteConnPreset(index: number): void {
    this.loadPresets();
    if (index < 0 || index >= this.connPresets.length) {
      return;
    }
    this.connPresets.splice(index, 1);
    this.persistPresets();
    this.renderNow();
  }

  /** Latest route.watch stamp (AppStore stores it from ConcordCore.onRoute). */
  routeStamp(): RouteStamp | null {
    return AppStore.get().route;
  }

  // ---- connection actions -------------------------------------------------

  selectConnection(id: string): void {
    this.selectedConnId = id;
    this.connExchanges = [];
    this.connExchangesFor = '';
    this.connExchangesLoaded = false;
    this.renderNow();
  }

  clearConnectionSelection(): void {
    this.selectedConnId = '';
    this.renderNow();
  }

  async closeConnection(id: string): Promise<void> {
    const n = Number(id);
    if (!isFinite(n)) {
      this.lastError = 'invalid connection id';
      this.renderNow();
      return;
    }
    try {
      await RequestsApi.closeConnections([n]);
      this.lastError = '';
    } catch (err) {
      this.lastError = requestsErrorText(err as Object);
    }
    this.renderNow();
  }

  async closeActiveConnections(): Promise<void> {
    const ids: number[] = [];
    for (const rec of this.records) {
      if (rec.status === 'active' && isFinite(rec.info.idNum)) {
        ids.push(rec.info.idNum);
      }
    }
    if (ids.length === 0) {
      return;
    }
    try {
      await RequestsApi.closeConnections(ids);
      this.lastError = '';
    } catch (err) {
      this.lastError = requestsErrorText(err as Object);
    }
    this.renderNow();
  }

  /**
   * Closes the active connections the list currently shows. With no filter
   * and no search this is connection.close {all:true}; otherwise the active
   * ids of the filtered rows ({ids:[u64]}).
   */
  async closeVisibleActive(): Promise<void> {
    const f = this.connFilter;
    const unfiltered = f.status === 'all' && f.query.trim() === '' && f.host === '' &&
      f.process === '' && f.rule === '' && f.chain === '' && f.conditions.length === 0;
    if (unfiltered) {
      await this.closeAllConnections();
      return;
    }
    const ids: number[] = [];
    for (const rec of this.connRows()) {
      if (rec.status === 'active' && isFinite(rec.info.idNum)) {
        ids.push(rec.info.idNum);
      }
    }
    if (ids.length === 0) {
      return;
    }
    try {
      await RequestsApi.closeConnections(ids);
      this.lastError = '';
    } catch (err) {
      this.lastError = requestsErrorText(err as Object);
    }
    this.renderNow();
  }

  async closeAllConnections(): Promise<void> {
    try {
      await RequestsApi.closeAll();
      this.lastError = '';
    } catch (err) {
      this.lastError = requestsErrorText(err as Object);
    }
    this.renderNow();
  }

  /** rule.list lookup for the connection detail (cached after first success). */
  async ensureRules(force: boolean = false): Promise<void> {
    if (this.rulesLoaded && !force) {
      return;
    }
    const session = this.session;
    const list = await RequestsApi.ruleList();
    if (session !== this.session) {
      return;
    }
    this.rules = list;
    if (list.length > 0) {
      this.rulesLoaded = true;
    }
    this.renderNow();
  }

  /** mitm.exchanges {connection} for the connection detail HTTP tab. */
  async loadConnExchanges(connId: string): Promise<void> {
    const n = Number(connId);
    if (!isFinite(n)) {
      return;
    }
    if ((this.connExchangesLoaded || this.connExchangesLoading) && this.connExchangesFor === connId) {
      return;
    }
    const session = this.session;
    this.connExchangesLoaded = false;
    this.connExchangesLoading = true;
    this.connExchangesFor = connId;
    this.renderNow();
    const list = await RequestsApi.mitmExchanges(n);
    if (session === this.session && this.connExchangesFor === connId) {
      this.connExchanges = list.exchanges;
      this.connExchangesCapturing = list.capturing;
      this.connExchangesLoaded = true;
      this.connExchangesLoading = false;
      this.renderNow();
    }
  }

  // ---- DNS ----------------------------------------------------------------

  /** Called by the DNS segment with its actual visibility (foreground + page + segment). */
  setDnsSegmentVisible(visible: boolean): void {
    this.dnsSegmentVisible = visible;
    this.refreshDnsWant();
  }

  /** Opens dns.watch for the visible DNS segment (idempotent while wanted). */
  ensureDnsWatch(): void {
    this.setDnsSegmentVisible(true);
  }

  /** Unsubscribes the remote DNS watch as soon as the segment/app/page is hidden. */
  stopDnsWatch(): void {
    this.setDnsSegmentVisible(false);
  }

  private dnsDesiredNow(): boolean {
    return this.dnsSegmentVisible && this.foreground && this.activePages > 0 && this.host !== null;
  }

  private refreshDnsWant(): void {
    if (!this.dnsDesiredNow()) {
      // Invalidate any in-flight open for the old visibility state; its late
      // reply must be ignored and must not touch a newer subscription.
      this.dnsAttempt++;
      this.dnsOpening = false;
      if (this.dnsRemote) {
        this.dnsRemote = false;
        this.dnsApplied = false;
        RequestsApi.unwatchDns();
      } else {
        this.dnsApplied = false;
      }
      return;
    }
    this.ensureDnsWatchOpen();
  }

  /**
   * Starts a remote open immediately when wanted. A previous open RPC that is
   * still pending is superseded by token, never awaited (ConcordCore cancels
   * the old definition synchronously in subscribe/unwatch), so hide -> show
   * cannot block for the 30 s open timeout and a late old reply cannot clear
   * the new subscription.
   */
  private ensureDnsWatchOpen(): void {
    if (!this.dnsDesiredNow() || this.dnsApplied || this.dnsOpening) {
      return;
    }
    const host = this.host;
    if (host === null || !host.core.isConnected()) {
      return; // onCoreConnected resumes when still wanted
    }
    const attempt = ++this.dnsAttempt;
    this.dnsOpening = true;
    this.dnsRemote = true;
    let request: Promise<boolean>;
    try {
      request = RequestsApi.watchDns();
    } catch (err) {
      this.dnsOpening = false;
      this.dnsRemote = false;
      this.dnsApplied = false;
      RequestsApi.unwatchDns();
      return;
    }
    request.then((ok: boolean) => {
      if (attempt !== this.dnsAttempt || !this.dnsOpening) {
        return; // superseded; never touch the newer subscription/state
      }
      this.dnsOpening = false;
      if (!this.dnsDesiredNow() || this.host !== host || !host.core.isConnected()) {
        if (this.dnsRemote) {
          this.dnsRemote = false;
          this.dnsApplied = false;
          RequestsApi.unwatchDns();
        }
        return;
      }
      if (ok) {
        this.dnsApplied = true;
        return;
      }
      this.dnsRemote = false;
      this.dnsApplied = false;
      RequestsApi.unwatchDns();
    }).catch(() => {
      if (attempt !== this.dnsAttempt || !this.dnsOpening) {
        return;
      }
      this.dnsOpening = false;
      if (this.dnsRemote) {
        this.dnsRemote = false;
        this.dnsApplied = false;
        RequestsApi.unwatchDns();
      }
    });
  }

  setDnsQuery(query: string): void {
    this.dnsQuery = query;
    this.renderNow();
  }

  setDnsStatus(status: string): void {
    this.dnsStatus = status;
    this.renderNow();
  }

  dnsRows(): DnsEntry[] {
    return this.dns;
  }

  selectDns(id: number): void {
    this.dnsId++;
    this.dnsQueryLoading = false;
    this.selectedDnsId = id;
    this.dnsQueryResult = null;
    this.dnsQueryError = '';
    this.renderNow();
  }

  clearDnsSelection(): void {
    this.dnsId++;
    this.dnsQueryLoading = false;
    this.selectedDnsId = -1;
    this.dnsQueryResult = null;
    this.dnsQueryError = '';
    this.renderNow();
  }

  /** dns.query {name, qtype?} → DnsQueryResult (DnsDetail live lookup). */
  async runDnsQuery(name: string, qtype: string): Promise<void> {
    if (name === '') {
      return;
    }
    const request = ++this.dnsId;
    this.dnsQueryLoading = true;
    this.dnsQueryError = '';
    this.dnsQueryResult = null;
    this.renderNow();
    try {
      const res = await RequestsApi.dnsQuery(name, qtype);
      if (request !== this.dnsId) {
        return;
      }
      if (res === null) {
        this.dnsQueryError = 'not_found';
      } else {
        this.dnsQueryResult = res;
      }
    } catch (err) {
      if (request !== this.dnsId) {
        return;
      }
      this.dnsQueryError = requestsErrorText(err as Object);
    }
    this.dnsQueryLoading = false;
    this.renderNow();
  }

  dnsEntryById(id: number): DnsEntry | null {
    for (const e of this.dns) {
      if (e.id === id) {
        return e;
      }
    }
    return null;
  }

  async flushFakeIp(): Promise<void> {
    try {
      await RequestsApi.flushFakeIp();
      this.notice = 'dnsFakeIpFlushed';
      this.lastError = '';
    } catch (err) {
      this.lastError = requestsErrorText(err as Object);
    }
    this.renderNow();
  }

  async clearDnsCache(): Promise<void> {
    try {
      await RequestsApi.clearDnsCache();
      this.notice = 'dnsCacheCleared';
      this.lastError = '';
    } catch (err) {
      this.lastError = requestsErrorText(err as Object);
    }
    this.renderNow();
  }

  clearNotice(): void {
    this.notice = '';
  }

  // ---- MITM aggregate (HTTP segment) -------------------------------------

  private updateStatusCounts(): void {
    const counts: Record<string, number> = {};
    for (const row of this.mitmExchanges) {
      if (row.statusClass !== '') {
        counts[row.statusClass] = (counts[row.statusClass] ?? 0) + 1;
      }
    }
    this.mitmStatusFacets = counts;
  }

  private applyMitmPage(page: MitmQueryAnswer, replace: boolean): void {
    this.mitmCapturing = page.capturing;
    this.mitmHeld = page.held;
    this.mitmMatched = page.matched;
    if (page.facets !== null) {
      this.mitmStatusFacets = page.facets.status;
    }
    this.mitmNext = page.next !== undefined ? page.next : 0;
    this.mitmMedianDuration = page.medianDuration !== undefined ? page.medianDuration : -1;
    if (replace) {
      this.mitmExchanges = page.exchanges.slice();
      return;
    }
    // Merge: new page first, then the held rows not in it (keeps paged rows).
    const seen: Set<number> = new Set<number>();
    const out: MitmExchangeSummary[] = [];
    for (const ex of page.exchanges) {
      if (!seen.has(ex.id)) {
        seen.add(ex.id);
        out.push(ex);
      }
    }
    for (const old of this.mitmExchanges) {
      if (!seen.has(old.id)) {
        seen.add(old.id);
        out.push(old);
      }
    }
    this.mitmExchanges = out;
  }

  private currentMitmFilter(): MitmQueryFilter {
    const f = emptyMitmFilter();
    f.text = this.mitmText.trim();
    if (this.mitmStatus !== '') {
      f.statuses = [this.mitmStatus];
    }
    return f;
  }

  /** First page of mitm.query (HTTP segment refresh/poll). */
  async refreshMitm(): Promise<void> {
    if (this.mitmLoading) {
      return;
    }
    const query = ++this.queryId;
    this.mitmLoading = true;
    this.render();
    try {
      const page = await RequestsApi.mitmQuery(this.currentMitmFilter(), 0, 64, true);
      if (query !== this.queryId) {
        return;
      }
      if (page !== null) {
        this.applyMitmPage(page, !this.mitmPaged);
        this.updateStatusCounts();
        this.mitmLoaded = true;
        this.lastError = '';
      }
    } catch (err) {
      if (query !== this.queryId) {
        return;
      }
      this.lastError = requestsErrorText(err as Object);
    }
    this.mitmLoading = false;
    this.render();
  }

  /** Load-more: the `next` cursor of the last page as `before`. */
  async loadMoreMitm(): Promise<void> {
    if (this.mitmLoading || this.mitmNext === 0) {
      return;
    }
    const query = ++this.queryId;
    this.mitmLoading = true;
    this.render();
    try {
      const page = await RequestsApi.mitmQuery(this.currentMitmFilter(), this.mitmNext, 64, false);
      if (query !== this.queryId) {
        return;
      }
      if (page !== null) {
        this.applyMitmPage(page, false);
        this.updateStatusCounts();
        this.mitmPaged = true;
        this.lastError = '';
      }
    } catch (err) {
      if (query !== this.queryId) {
        return;
      }
      this.lastError = requestsErrorText(err as Object);
    }
    this.mitmLoading = false;
    this.render();
  }

  setMitmText(text: string): void {
    if (text === this.mitmText) {
      return;
    }
    this.invalidateQuery();
    this.mitmText = text;
    this.renderNow();
  }

  private invalidateQuery(): void {
    this.queryId++;
    this.mitmLoading = false;
    this.mitmPaged = false;
    this.mitmNext = 0;
  }

  /** Status-class facet chip: toggles the pick and re-queries the first page. */
  setMitmStatus(statusClass: string): void {
    this.mitmStatus = this.mitmStatus === statusClass ? '' : statusClass;
    this.invalidateQuery();
    this.renderNow();
    this.refreshMitm().catch(() => {
      // lastError is set by the state
    });
  }

  /** Sorted status-class facet keys (1xx..5xx) with a non-zero count. */
  mitmStatusFacetKeys(): string[] {
    const out: string[] = [];
    const keys = Object.keys(this.mitmStatusFacets);
    for (const k of keys) {
      if (this.mitmStatusFacets[k] > 0) {
        out.push(k);
      }
    }
    out.sort();
    return out;
  }

  resetMitmList(): void {
    this.mitmExchanges = [];
    this.mitmLoaded = false;
    this.invalidateQuery();
    this.mitmMatched = 0;
    this.mitmHeld = 0;
    this.mitmCapturing = false;
    this.renderNow();
  }

  // ---- exchange detail ----------------------------------------------------

  async openExchange(id: number): Promise<void> {
    const request = ++this.detailId;
    this.exchangeId = id;
    this.exchangeDetail = null;
    this.exchangeError = '';
    this.exchangeLoading = true;
    this.bodyResponse = false;
    this.bodyText = '';
    this.bodyLoaded = false;
    this.bodyLoading = false;
    this.bodyTruncated = false;
    this.bodyError = '';
    this.renderNow();
    try {
      const detail = await RequestsApi.mitmExchange(id);
      if (request !== this.detailId || this.exchangeId !== id) {
        return;
      }
      if (detail === null) {
        this.exchangeError = 'not_found';
      } else {
        this.exchangeDetail = detail;
      }
    } catch (err) {
      if (request === this.detailId && this.exchangeId === id) {
        this.exchangeError = requestsErrorText(err as Object);
      }
    }
    if (request === this.detailId && this.exchangeId === id) {
      this.exchangeLoading = false;
      this.renderNow();
    }
  }

  closeExchange(): void {
    this.detailId++;
    this.bodyLoading = false;
    this.exchangeId = 0;
    this.exchangeDetail = null;
    this.exchangeError = '';
    this.exchangeLoading = false;
    this.bodyText = '';
    this.bodyLoaded = false;
    this.bodyError = '';
    this.renderNow();
  }

  /** mitm.body {id, response} — decoded text (base64 → UTF-8). */
  async loadExchangeBody(response: boolean): Promise<void> {
    const id = this.exchangeId;
    if (id === 0 || this.bodyLoading) {
      return;
    }
    const request = this.detailId;
    this.bodyResponse = response;
    this.bodyLoading = true;
    this.bodyLoaded = false;
    this.bodyError = '';
    this.bodyText = '';
    this.bodyTruncated = false;
    this.renderNow();
    try {
      const body = await RequestsApi.mitmBody(id, response);
      if (request !== this.detailId || this.exchangeId !== id || this.bodyResponse !== response) {
        return;
      }
      if (body === null) {
        this.bodyError = 'not_found';
      } else {
        this.bodyText = RequestsApi.decodeBodyText(body.data);
        this.bodyTruncated = body.truncated;
        this.bodyLoaded = true;
      }
    } catch (err) {
      if (request !== this.detailId) {
        return;
      }
      this.bodyError = requestsErrorText(err as Object);
    }
    this.bodyLoading = false;
    this.renderNow();
  }
}
