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
  MitmExchangeSummary
} from '../../services/models/RequestsModels';
import { RequestsState } from '../../services/state/RequestsState';
import { SegmentedControl, ChoiceChips } from '../common/SegmentedControl';
import { SearchField } from '../common/SearchField';
import { ConnectionDetail } from './ConnectionDetail';
import { DnsDetail } from './DnsDetail';
import { ExchangeDetail } from './ExchangeDetail';
import { MemoryDetailPage } from './MemoryDetailPage';
import { clockHms, formatDuration, hostPort } from './Format';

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

const SEGMENT_CONNECTIONS: string = 'connections';
const SEGMENT_HTTP: string = 'http';
const SEGMENT_DNS: string = 'dns';
const HTTP_POLL_MS: number = 1500;

@Component
export struct RequestsView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  /** Bumped on every AppStore notify so the store-driven lists re-render. */
  @State rev: number = 0;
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

  aboutToAppear(): void {
    this.unsub = this.store.subscribe(() => {
      this.rev++;
    });
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
    this.stopPoll();
    this.state.stopDnsWatch();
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
    if (seg === SEGMENT_DNS) {
      this.stopPoll();
      this.state.ensureDnsWatch();
    } else if (seg === SEGMENT_HTTP) {
      if (!this.state.mitmLoaded) {
        this.state.refreshMitm().catch(() => {
          // lastError is set by the state
        });
      }
      this.startPoll();
    } else {
      this.stopPoll();
    }
  }

  private startPoll(): void {
    if (this.pollTimer !== -1) {
      return;
    }
    this.pollTimer = setInterval(() => {
      this.state.refreshMitm().catch(() => {
        // lastError is set by the state
      });
    }, HTTP_POLL_MS);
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
    return this.state.connFacetsAll();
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
      if (status === 'failed' && !(e.error !== '' || (e.rcode !== '' && e.rcode.toUpperCase() !== 'NOERROR' && e.rcode !== '0'))) {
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
    return e.error !== '' || (e.rcode !== '' && e.rcode.toUpperCase() !== 'NOERROR' && e.rcode !== '0');
  }

  private mitmRows(): MitmExchangeSummary[] {
    if (this.rev < 0) {
      return [];
    }
    return this.state.mitmExchanges;
  }

  private connRowKey(r: ConnRecord): string {
    return r.info.id + ':' + r.status + ':' + r.info.upload.toString() + ':' + r.info.download.toString();
  }

  private mitmRowKey(ex: MitmExchangeSummary): string {
    return ex.id.toString() + ':' + ex.status.toString() + ':' + ex.duration.toString() + ':' + ex.pending.toString();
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

  // ---- builders: chips ----------------------------------------------------

  @Builder
  statusChipRow(options: FilterOption[], kind: string) {
    Scroll() {
      Row({ space: 6 }) {
        ForEach(options, (opt: FilterOption) => {
          Text(opt.label)
            .fontSize(12)
            .fontWeight(opt.selected ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(opt.selected ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(16)
            .backgroundColor(opt.selected ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
            .onClick(() => {
              if (kind === 'conn') {
                this.state.setConnStatus(opt.value);
              } else {
                this.state.setDnsStatus(opt.value);
              }
            })
        }, (opt: FilterOption) => opt.value + ':' + (opt.selected ? '1' : '0'))
      }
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
      .padding({ top: 8, bottom: 2 })
  }

  // ---- builders: connections segment --------------------------------------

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
        Text(Strings.t(K.condition) + (this.conditions().length > 0 ? ' (' + this.conditions().length.toString() + ')' : ''))
          .fontSize(12)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(14)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.condSheetOpen = true;
          })
        if (this.conditions().length > 0) {
          Text(this.conditionPreview())
            .fontSize(11)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
      }
      .width('100%')
      .padding({ top: 6, bottom: 2 })
      .alignItems(VerticalAlign.Center)

      if (this.conditions().length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.conditions(), (c: ConnCondition, index: number) => {
            Text(this.conditionText(c) + '  ✕')
              .fontSize(11)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .margin({ right: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(this.theme.colors.surfaceContainer)
              .onClick(() => {
                this.state.removeConnCondition(index);
              })
          }, (c: ConnCondition, index: number) => 'f' + index.toString() + ':' + c.field + ':' + c.op + ':' + c.value)
        }
        .width('100%')
      }

      if (this.hasConnConditions()) {
        Text(Strings.t(K.clearText) + ' / ' + Strings.t(K.condition))
          .fontSize(12)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ top: 6, bottom: 6 })
          .onClick(() => {
            this.state.clearConnConditions();
          })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 14, right: 14, bottom: 6 })
  }

  // ---- builders: condition editor sheet -----------------------------------

  @Builder
  conditionSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .onClick(() => {
          this.condSheetOpen = false;
        })
      Column() {
        Row() {
          Text(Strings.t(K.condition))
            .fontSize(this.theme.scaled(16))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .layoutWeight(1)
          Text(Strings.t(K.close))
            .fontSize(13)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 10, right: 4, top: 6, bottom: 6 })
            .onClick(() => {
              this.condSheetOpen = false;
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column() {
            Text(Strings.t(K.conditionTip))
              .fontSize(11)
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ top: 4, bottom: 8 })

            Text(Strings.t(K.conditionField))
              .fontSize(12)
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ bottom: 4 })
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

            Row({ space: 6 }) {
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
              Text(Strings.t(K.add))
                .fontSize(13)
                .fontColor(this.theme.colors.onPrimary)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .borderRadius(18)
                .backgroundColor(this.theme.colors.primary)
                .onClick(() => {
                  this.addCondition();
                })
            }
            .width('100%')
            .padding({ top: 8, bottom: 4 })
            .alignItems(VerticalAlign.Center)

            Text(this.conditionPreview())
              .fontSize(11)
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ bottom: 6 })

            if (this.conditions().length > 0) {
              Row() {
                Text(Strings.t(K.conditionRows))
                  .fontSize(11)
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .layoutWeight(1)
                Text(Strings.t(K.clearAll))
                  .fontSize(12)
                  .fontColor(this.theme.colors.primary)
                  .fontFamily(this.theme.fontFamily)
                  .padding({ left: 10, right: 4, top: 4, bottom: 4 })
                  .onClick(() => {
                    this.state.clearConditionRows();
                  })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.conditions(), (c: ConnCondition, index: number) => {
                  Text(this.conditionText(c) + '  ✕')
                    .fontSize(11)
                    .fontColor(this.theme.colors.onSurface)
                    .fontFamily(this.theme.fontFamily)
                    .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                    .margin({ right: 6, bottom: 6 })
                    .borderRadius(14)
                    .backgroundColor(this.theme.colors.surfaceContainer)
                    .onClick(() => {
                      this.state.removeConnCondition(index);
                    })
                }, (c: ConnCondition, index: number) => 's' + index.toString() + ':' + c.field + ':' + c.op + ':' + c.value)
              }
              .width('100%')
            }

            Text(Strings.t(K.filters))
              .fontSize(12)
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ top: 12, bottom: 4 })

            Row({ space: 6 }) {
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
              Text(Strings.t(K.save))
                .fontSize(13)
                .fontColor(this.theme.colors.primary)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                .borderRadius(18)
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
                  Text(p.name)
                    .fontSize(13)
                    .fontColor(this.theme.colors.onSurface)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .layoutWeight(1)
                    .padding({ top: 6, bottom: 6 })
                    .onClick(() => {
                      this.state.applyConnPreset(index);
                    })
                  Text(Strings.t(K.delete))
                    .fontSize(11)
                    .fontColor(this.theme.colors.error)
                    .fontFamily(this.theme.fontFamily)
                    .padding({ left: 8, right: 8, top: 5, bottom: 5 })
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
        .padding({ top: 2 })
      }
      .width('100%')
      .height('82%')
      .backgroundColor(this.theme.colors.background)
      .borderRadius({ topLeft: 20, topRight: 20 })
      .padding({ left: 14, right: 14, top: 12, bottom: 16 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  connRow(r: ConnRecord) {
    Row({ space: 8 }) {
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(hostPort(this.hostOf(r), r.info.destinationPort))
            .fontSize(this.theme.scaled(14))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (r.status === 'active') {
            Text(Strings.t(K.connectionsActive))
              .fontSize(10)
              .fontColor(this.theme.colors.success)
              .fontFamily(this.theme.fontFamily)
          } else if (r.info.failure !== undefined || r.endReason === 'failed') {
            Text(Strings.t(K.connectionsFailed))
              .fontSize(10)
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text(r.info.network + ' · ' + r.info.inboundType + ' · ' + r.info.rule +
          (r.info.rulePayload !== '' ? ' · ' + r.info.rulePayload : ''))
          .fontSize(11)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Text((r.info.chains.length > 0 ? r.info.chains.join(' → ') + ' · ' : '') +
          (r.info.process !== undefined && r.info.process !== '' ? r.info.process + ' · ' : '') +
          '↑ ' + formatBytes(r.info.upload) + ' ↓ ' + formatBytes(r.info.download) + ' · ' +
          formatDuration(r.closedAt > 0 ? r.closedAt - r.info.start : Date.now() - r.info.start))
          .fontSize(11)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (r.status === 'active') {
        Text(Strings.t(K.close))
          .fontSize(11)
          .fontColor(this.theme.colors.error)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .borderRadius(12)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.state.closeConnection(r.info.id).catch(() => {
              // lastError is set by the state
            });
          })
      }
    }
    .width('100%')
    .padding(10)
    .borderRadius(12)
    .backgroundColor(this.theme.colors.surface)
    .onClick(() => {
      this.state.selectConnection(r.info.id);
    })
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

  @Builder
  connectionsSegment() {
    Column() {
      this.statusChipRow(this.connStatusOptions(), 'conn')
      Row({ space: 6 }) {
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
        Text(Strings.t(K.filter))
          .fontSize(12)
          .fontColor(this.filterOpen ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .borderRadius(16)
          .backgroundColor(this.filterOpen ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.filterOpen = !this.filterOpen;
          })
        if (this.totals().active > 0) {
          Text(Strings.t(K.closeActiveConnections))
            .fontSize(12)
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .borderRadius(16)
            .backgroundColor(this.theme.colors.surfaceContainer)
            .onClick(() => {
              this.state.closeVisibleActive().catch(() => {
                // lastError is set by the state
              });
            })
        }
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 8, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      if (this.filterOpen) {
        Scroll() {
          this.filterPanel()
        }
        .constraintSize({ maxHeight: 260 })
        .scrollBar(BarState.Auto)
        .width('100%')
      }

      Text(this.connHeaderText())
        .fontSize(11)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 16, right: 16, top: 2, bottom: 4 })

      if (this.connRows().length === 0) {
        Column({ space: 6 }) {
          Text(Strings.t(K.noData))
            .fontSize(this.theme.scaled(15))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
          Text(this.connEmptyHint())
            .fontSize(12)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .width('100%')
        .padding({ top: 32, bottom: 32 })
        .layoutWeight(1)
        .justifyContent(FlexAlign.Start)
      } else {
        List({ space: 6 }) {
          ForEach(this.connRows(), (r: ConnRecord) => {
            ListItem() {
              this.connRow(r)
            }
          }, (r: ConnRecord) => this.connRowKey(r))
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
  httpSegment() {
    Column() {
      Row({ space: 6 }) {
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
        Text(Strings.t(K.search))
          .fontSize(12)
          .fontColor(this.theme.colors.onPrimary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .borderRadius(16)
          .backgroundColor(this.theme.colors.primary)
          .onClick(() => {
            this.state.resetMitmList();
            this.state.refreshMitm().catch(() => {
              // lastError is set by the state
            });
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 8, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      if (this.mitmFacetKeys().length > 0) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.mitmFacetKeys(), (k: string) => {
              Text(this.mitmFacetLabel(k))
                .fontSize(11)
                .fontWeight(this.state.mitmStatus === k ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.state.mitmStatus === k ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 11, right: 11, top: 5, bottom: 5 })
                .borderRadius(14)
                .backgroundColor(this.state.mitmStatus === k ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
                .onClick(() => {
                  this.state.setMitmStatus(k);
                })
            }, (k: string) => k + ':' + (this.state.mitmStatus === k ? '1' : '0') + ':' + (this.state.mitmStatusFacets[k] !== undefined ? this.state.mitmStatusFacets[k].toString() : '0') + ':' + this.rev.toString())
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .padding({ left: 14, right: 14, top: 2, bottom: 2 })
      }

      Text(this.mitmHeaderText())
        .fontSize(11)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 16, right: 16, top: 2, bottom: 4 })

      if (this.mitmRows().length === 0) {
        Column({ space: 6 }) {
          Text(this.mitmEmptyText())
            .fontSize(this.theme.scaled(15))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
          Text(this.mitmHintText())
            .fontSize(12)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .width('100%')
        .padding({ top: 32, bottom: 32 })
        .layoutWeight(1)
        .justifyContent(FlexAlign.Start)
      } else {
        List({ space: 6 }) {
          ForEach(this.mitmRows(), (ex: MitmExchangeSummary) => {
            ListItem() {
              this.exchangeRow(ex)
            }
          }, (ex: MitmExchangeSummary) => this.mitmRowKey(ex))
          if (this.mitmHasMore()) {
            ListItem() {
              Row() {
                Text(this.mitmMoreLabel())
                  .fontSize(13)
                  .fontColor(this.theme.colors.primary)
                  .fontFamily(this.theme.fontFamily)
                  .padding({ left: 16, right: 16, top: 10, bottom: 10 })
                  .borderRadius(18)
                  .backgroundColor(this.theme.colors.surfaceContainer)
                  .onClick(() => {
                    this.state.loadMoreMitm().catch(() => {
                      // lastError is set by the state
                    });
                  })
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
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

  @Builder
  exchangeRow(ex: MitmExchangeSummary) {
    Row({ space: 8 }) {
      Text(ex.method)
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onPrimary)
        .backgroundColor(this.theme.colors.primary)
        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        .borderRadius(6)
        .width(46)
        .textAlign(TextAlign.Center)
      Column({ space: 2 }) {
        Row({ space: 6 }) {
          Text(ex.host + ex.path)
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(ex.pending ? '…' : (ex.error !== '' ? Strings.t(K.error) : (ex.status > 0 ? ex.status.toString() : '-')))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(ex.error !== '' ? this.theme.colors.error : this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
        }
        .width('100%')

        Text(formatDuration(ex.duration) + ' · ↑ ' + formatBytes(ex.requestSize) + ' ↓ ' + formatBytes(ex.responseSize) +
          (ex.kind !== '' ? ' · ' + ex.kind : '') + (ex.rewritten ? ' · rewritten' : '') +
          (ex.answer !== '' ? ' · ' + ex.answer : '') +
          (ex.app !== undefined && ex.app.process !== '' ? ' · ' + ex.app.process : ''))
          .fontSize(11)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(10)
    .borderRadius(12)
    .backgroundColor(this.theme.colors.surface)
    .onClick(() => {
      this.state.openExchange(ex.id).catch(() => {
        // exchange overlay shows the error
      });
    })
  }

  // ---- builders: DNS segment ----------------------------------------------

  @Builder
  dnsSegment() {
    Column() {
      this.statusChipRow(this.dnsStatusOptions(), 'dns')
      Row({ space: 6 }) {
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
        Text(Strings.t(K.dnsQueries))
          .fontSize(12)
          .fontColor(this.theme.colors.onPrimary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .borderRadius(16)
          .backgroundColor(this.theme.colors.primary)
          .onClick(() => {
            const name = this.state.dnsQuery.trim();
            if (name !== '') {
              this.manualDnsName = name;
            }
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 8, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      Row({ space: 8 }) {
        Text(Strings.t(K.fakeIpMapping) + ' ↺')
          .fontSize(12)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(14)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.state.flushFakeIp().catch(() => {
              // lastError is set by the state
            });
          })
        Text(Strings.t(K.clearDnsCache))
          .fontSize(12)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(14)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.state.clearDnsCache().catch(() => {
              // lastError is set by the state
            });
          })
        Blank()
        Text(this.dnsCountText())
          .fontSize(11)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 2, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      if (this.dnsRows().length === 0) {
        Column({ space: 6 }) {
          Text(this.dnsEmptyText())
            .fontSize(this.theme.scaled(15))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
        }
        .width('100%')
        .padding({ top: 32, bottom: 32 })
        .layoutWeight(1)
        .justifyContent(FlexAlign.Start)
      } else {
        List({ space: 6 }) {
          ForEach(this.dnsRows(), (e: DnsEntry) => {
            ListItem() {
              this.dnsRow(e)
            }
          }, (e: DnsEntry) => e.id.toString() + ':' + e.cached.toString() + ':' + e.rcode + ':' + e.answers.length.toString())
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

  @Builder
  dnsRow(e: DnsEntry) {
    Row({ space: 8 }) {
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(e.domain)
            .fontSize(this.theme.scaled(14))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(e.type)
            .fontSize(10)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            .borderRadius(5)
            .backgroundColor(this.theme.colors.surfaceContainer)
          if (e.cached) {
            Text(Strings.t(K.cache))
              .fontSize(10)
              .fontColor(this.theme.colors.success)
              .fontFamily(this.theme.fontFamily)
          }
          if (this.dnsFailed(e)) {
            Text(Strings.t(K.connectionsFailed))
              .fontSize(10)
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text((e.answers.length > 0 ? e.answers.join(', ') : (e.rcode !== '' ? e.rcode : '-')) +
          (e.upstream !== '' ? ' · ' + e.upstream : ''))
          .fontSize(11)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Text(e.initiator + (e.error !== '' ? ' · ' + e.error : '') + ' · ' + clockHms(e.time) + ' · ' + formatDuration(e.delay))
          .fontSize(11)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(10)
    .borderRadius(12)
    .backgroundColor(this.theme.colors.surface)
    .onClick(() => {
      this.state.selectDns(e.id);
    })
  }

  // ---- root ---------------------------------------------------------------

  build() {
    Stack() {
      Column() {
        if (this.rev >= 0) {
          Row({ space: 6 }) {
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
            Text(Strings.t(K.memoryInfo))
              .fontSize(12)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .padding({ left: 10, right: 10, top: 8, bottom: 8 })
              .borderRadius(16)
              .backgroundColor(this.theme.colors.surfaceContainer)
              .onClick(() => {
                this.showMemory = true;
              })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: 4 })
          .alignItems(VerticalAlign.Center)

          if (this.lastErrorText() !== '') {
            Text(this.lastErrorText())
              .fontSize(11)
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ left: 16, right: 16, top: 2, bottom: 2 })
          }
          if (this.noticeText() !== '') {
            Text(this.noticeText())
              .fontSize(11)
              .fontColor(this.theme.colors.success)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ left: 16, right: 16, top: 2, bottom: 2 })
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
          }
        })
      }
      if (this.showMemory) {
        MemoryDetailPage({
          showHeader: true,
          onClose: () => {
            this.showMemory = false;
          }
        })
      }
      if (this.condSheetOpen) {
        this.conditionSheet()
      }
    }
    .width('100%')
    .height('100%')
  }
}
