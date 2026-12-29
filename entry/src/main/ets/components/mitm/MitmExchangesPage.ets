/**
 * MITM exchanges view (WS7) — the MITM-side view of captured HTTPS exchanges
 * (FlClash `features/connection/mitm_exchanges.dart` + `mitm_exchange_detail.dart`
 * in a list + inline-detail form; WS5 owns the full Requests → HTTP segment,
 * integration decides which one is linked).
 *
 * Calls `mitm.query {filter, limit, facets}` (or `mitm.exchanges {connection}`
 * when opened with a connection id), `mitm.exchange {id}` for the detail and
 * `mitm.body {id, response}` for the request / response body (base64 decoded
 * for the preview).
 *
 * Visuals follow FlClash v0.9.7: RecordWell method leading, path title,
 * host + tonal labels subtitle, status/response-size trailing; the inline
 * detail uses SectionCard groups, TimingCardView and a monospace body well.
 */
import { LiveListSource } from '../requests/LiveListSource';
import { util } from '@kit.ArkTS';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { SubPageArg } from '../../services/SubPageRegistry';
import { MitmApi } from '../../services/MitmApi';
import {
  MitmAction,
  MitmBody,
  MitmExchangeDetail,
  MitmExchangeList,
  MitmExchangeSummary,
  MitmFilter,
  MitmHeaderLine,
  MitmQueryAnswer,
  MitmRouteNote,
  mitmExchangeStatusLabel
} from '../../services/models/MitmModels';
import { Glyph } from '../common/Glyph';
import { LoadingRow } from '../common/LoadingRow';
import { SearchField } from '../common/SearchField';
import {
  DetailRowView,
  EmptyHint,
  NoticeBanner,
  RecordWell,
  SectionCard,
  TimingCardView,
  ToneLabel,
  httpStatusColor,
  millisText
} from '../requests/RecordsUi';

function isNumeric(text: string): boolean {
  if (text === '') {
    return false;
  }
  for (let i = 0; i < text.length; i++) {
    const c: number = text.charCodeAt(i);
    if (c < 48 || c > 57) {
      return false;
    }
  }
  return true;
}

@Component
export struct MitmExchangesView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;

  /** Connection id (decimal) for mitm.exchanges; '' -> mitm.query across connections. */
  @Prop connectionParam: string = '';
  onBack: () => void = () => {
  };

  @State empty: boolean = true;
  private rows: LiveListSource<MitmExchangeSummary> = new LiveListSource<MitmExchangeSummary>();
  private snapshot: number = 0;
  @State capturing: boolean = true;
  @State matched: number = 0;
  @State held: number = 0;
  @State loading: boolean = false;
  @State error: string = '';
  @State filterText: string = '';
  @State byConnection: boolean = false;

  @State selectedId: number = -1;
  @State detail: MitmExchangeDetail | null = null;
  @State detailLoading: boolean = false;
  @State bodyText: string = '';
  @State bodyTitle: string = '';
  @State bodyLoading: boolean = false;
  @State bodyIsResponse: boolean = false;

  aboutToAppear(): void {
    this.byConnection = isNumeric(this.connectionParam);
    void this.reload();
  }

  private replaceRows(rows: MitmExchangeSummary[]): void {
    this.snapshot++;
    this.rows.replace(rows);
    this.empty = rows.length === 0;
  }

  private async reload(): Promise<void> {
    this.loading = true;
    this.error = '';
    try {
      if (this.byConnection) {
        const list: MitmExchangeList = await MitmApi.exchanges(Number(this.connectionParam));
        this.replaceRows(list.exchanges);
        this.capturing = list.capturing;
        this.matched = list.exchanges.length;
        this.held = list.exchanges.length;
      } else {
        const filter: MitmFilter = new MitmFilter();
        filter.text = this.filterText.trim() !== '' ? this.filterText.trim() : '';
        const answer: MitmQueryAnswer = await MitmApi.query(filter, 64, -1, -1, true);
        this.replaceRows(answer.exchanges);
        this.capturing = answer.capturing;
        this.matched = answer.matched;
        this.held = answer.held;
      }
    } catch (err) {
      this.error = err instanceof Error ? (err as Error).message : String(err);
      this.replaceRows([]);
    } finally {
      this.loading = false;
    }
  }

  private async selectExchange(id: number): Promise<void> {
    this.selectedId = id;
    this.detail = null;
    this.bodyText = '';
    this.bodyTitle = '';
    this.bodyIsResponse = false;
    this.detailLoading = true;
    try {
      this.detail = await MitmApi.exchange(id);
      if (this.detail === null) {
        this.error = 'exchange no longer held';
      }
    } catch (err) {
      this.error = err instanceof Error ? (err as Error).message : String(err);
    } finally {
      this.detailLoading = false;
    }
  }

  private decodedPreview(body: MitmBody): string {
    if (body.data === '') {
      return '(empty)';
    }
    let text: string = '';
    try {
      const helper: util.Base64Helper = new util.Base64Helper();
      const bytes: Uint8Array = helper.decodeSync(body.data);
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
      text = decoder.decodeToString(bytes);
    } catch (err) {
      text = '(binary, ' + body.data.length.toString() + ' base64 chars)';
    }
    let control: number = 0;
    for (let i = 0; i < text.length; i++) {
      const c: number = text.charCodeAt(i);
      if (c === 0 || (c < 32 && c !== 9 && c !== 10 && c !== 13)) {
        control++;
      }
    }
    if (text.length > 0 && control * 10 > text.length) {
      return '(binary, ' + text.length.toString() + ' bytes)';
    }
    const limit: number = 6000;
    let out: string = text.length > limit ? text.substring(0, limit) + '\n…' : text;
    if (body.truncated) {
      out = out + '\n[truncated]';
    }
    if (body.encoding !== '') {
      out = '[encoding ' + body.encoding + ']\n' + out;
    }
    return out;
  }

  private async loadBody(response: boolean): Promise<void> {
    if (this.selectedId < 0) {
      return;
    }
    this.bodyIsResponse = response;
    this.bodyLoading = true;
    try {
      const body: MitmBody | null = await MitmApi.body(this.selectedId, response);
      this.bodyTitle = response ? Strings.t(K.responseBody) : Strings.t(K.requestBody);
      if (body === null) {
        this.bodyText = Strings.t(K.httpBodyNotKept);
      } else {
        this.bodyText = this.decodedPreview(body);
      }
    } catch (err) {
      this.bodyText = err instanceof Error ? (err as Error).message : String(err);
    } finally {
      this.bodyLoading = false;
    }
  }

  // ---- row helpers ---------------------------------------------------------

  private statusColor(row: MitmExchangeSummary): string {
    if (row.error !== '' || row.status >= 400) {
      return this.theme.colors.error;
    }
    return httpStatusColor(this.theme, row.status);
  }

  private statusTone(row: MitmExchangeSummary): string {
    if (row.error !== '' || row.status >= 400) {
      return 'error';
    }
    if (row.status >= 200 && row.status < 300) {
      return 'success';
    }
    return 'neutral';
  }

  private statusText(row: MitmExchangeSummary): string {
    if (row.pending) {
      return '…';
    }
    if (row.status > 0) {
      return row.status.toString();
    }
    return row.error !== '' ? Strings.t(K.connectionsFailed) : '-';
  }

  private headerLines(list: MitmHeaderLine[]): string {
    let out: string = '';
    for (const h of list) {
      for (const v of h.values) {
        out += (out !== '' ? '\n' : '') + h.name + ': ' + v;
      }
    }
    return out;
  }

  private detailStatusText(d: MitmExchangeDetail): string {
    if (d.summary.pending) {
      return '…';
    }
    if (d.summary.error !== '') {
      return d.summary.error;
    }
    return mitmExchangeStatusLabel(d.summary);
  }

  // ---- builders ------------------------------------------------------------

  @Builder
  headerRow() {
    Row({ space: 8 }) {
      Stack({ alignContent: Alignment.Center }) {
        Glyph({ icon: $r('app.media.ic_arrow_back'), iconSize: 22, tint: this.theme.colors.onSurface })
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(this.theme.colors.surface)
      .onClick(() => {
        this.onBack();
      })
      Text(Strings.t(K.httpRequests))
        .fontSize(this.theme.scaled(18))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      Stack({ alignContent: Alignment.Center }) {
        Glyph({ icon: $r('app.media.ic_reset'), iconSize: 20, tint: this.theme.colors.primary })
      }
      .width(40)
      .height(40)
      .borderRadius(20)
      .backgroundColor(this.theme.colors.surface)
      .onClick(() => {
        void this.reload();
      })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 6 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  searchRow() {
    Row({ space: 8 }) {
      Row() {
        SearchField({
          text: this.filterText,
          placeholder: Strings.t(K.search),
          onTextChange: (v: string) => {
            this.filterText = v;
          }
        })
      }
      .layoutWeight(1)
      Text(Strings.t(K.search))
        .fontSize(this.theme.scaled(13))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onPrimary)
        .fontFamily(this.theme.fontFamily)
        .padding({ left: 14, right: 14, top: 11, bottom: 11 })
        .borderRadius(20)
        .backgroundColor(this.theme.colors.primary)
        .onClick(() => {
          void this.reload();
        })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 4, bottom: 4 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  exchangeRow(row: MitmExchangeSummary) {
    Row({ space: 10 }) {
      RecordWell({ label: row.method !== '' ? row.method : '?', wellSize: 40 })
      Column({ space: 4 }) {
        Text(row.path !== '' ? row.path : (row.host + row.path))
          .fontSize(this.theme.scaled(14))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Row({ space: 6 }) {
          Text(row.host)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          ToneLabel({ label: millisText(row.duration), tone: 'neutral' })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        if (row.error !== '' || row.rewritten) {
          Row({ space: 6 }) {
            if (row.error !== '') {
              ToneLabel({ label: row.error, tone: 'error' })
            }
            if (row.rewritten) {
              ToneLabel({ label: Strings.t(K.httpRewritten), tone: 'warning' })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Column({ space: 2 }) {
        Text(this.statusText(row))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.statusColor(row))
          .fontFamily(this.theme.fontFamily)
        Text(row.responseSize > 0 ? formatSize(row.responseSize) : '—')
          .fontSize(this.theme.scaled(10))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .padding({ left: 10, right: 12, top: 10, bottom: 10 })
    .margin({ bottom: 6 })
    .borderRadius(18)
    .backgroundColor(this.selectedId === row.id ? this.theme.colors.surfaceContainer : this.theme.colors.surface)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      void this.selectExchange(row.id);
    })
  }

  @Builder
  detailView() {
    Column() {
      if (this.detailLoading) {
        LoadingRow({ label: '' })
      } else if (this.detail !== null) {
        this.detailCards(this.detail as MitmExchangeDetail)
      } else {
        EmptyHint({ title: Strings.t(K.noData), description: '' })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  detailCards(d: MitmExchangeDetail) {
    Column({ space: 12 }) {
      SectionCard({ title: Strings.t(K.basicInfo) }) {
        Column() {
          Row({ space: 10 }) {
            RecordWell({ label: d.summary.method, wellSize: 40 })
            Column({ space: 2 }) {
              Text(d.summary.url)
                .fontSize(this.theme.scaled(13))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily('monospace')
                .copyOption(CopyOptions.LocalDevice)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 10, bottom: 8 })
          .alignItems(VerticalAlign.Center)

          DetailRowView({
            label: Strings.t(K.status),
            value: this.detailStatusText(d),
            danger: d.summary.error !== '' || d.summary.status >= 400,
            valueColor: this.statusColor(d.summary),
            copyable: false
          })
          DetailRowView({
            label: Strings.t(K.time),
            value: millisText(d.summary.duration) + ' · ttfb ' + millisText(d.ttfb)
          })
          DetailRowView({
            label: Strings.t(K.protocol),
            value: d.proto + (d.summary.rewritten ? ' · ' + Strings.t(K.httpRewritten) : '')
          })
          if (d.summary.error !== '') {
            DetailRowView({ label: Strings.t(K.error), value: d.summary.error, danger: true, stacked: true })
          }
        }
        .width('100%')
      }

      if (d.route !== null) {
        SectionCard({ title: Strings.t(K.rule) }) {
          Column() {
            DetailRowView({
              label: Strings.t(K.rule),
              value: (d.route as MitmRouteNote).rule +
                ((d.route as MitmRouteNote).rulePayload !== '' ? ' ' + (d.route as MitmRouteNote).rulePayload : '')
            })
            DetailRowView({
              label: Strings.t(K.connection),
              value: (d.route as MitmRouteNote).chains.length > 0 ?
                (d.route as MitmRouteNote).chains.join(' ← ') : '-'
            })
          }
          .width('100%')
        }
      }

      SectionCard({ title: Strings.t(K.httpTiming) }) {
        Column() {
          TimingCardView({ waiting: d.ttfb, total: d.summary.duration })
        }
        .width('100%')
        .padding(10)
      }

      SectionCard({ title: Strings.t(K.httpBodyImage) }) {
        Column() {
          Row({ space: 8 }) {
            Text(Strings.t(K.requestBody))
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor(!this.bodyIsResponse ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .padding({ left: 14, right: 14, top: 8, bottom: 8 })
              .borderRadius(16)
              .backgroundColor(!this.bodyIsResponse ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
              .onClick(() => {
                void this.loadBody(false);
              })
            Text(Strings.t(K.responseBody))
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.bodyIsResponse ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .padding({ left: 14, right: 14, top: 8, bottom: 8 })
              .borderRadius(16)
              .backgroundColor(this.bodyIsResponse ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
              .onClick(() => {
                void this.loadBody(true);
              })
            if (this.bodyLoading) {
              Text('…')
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.onSurfaceVariant)
            }
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 10, bottom: 8 })
          .alignItems(VerticalAlign.Center)

          if (this.bodyText !== '') {
            Column({ space: 4 }) {
              Text(this.bodyTitle)
                .fontSize(this.theme.scaled(12))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .width('100%')
              Text(this.bodyText)
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurface)
                .fontFamily('monospace')
                .copyOption(CopyOptions.LocalDevice)
                .width('100%')
                .padding(12)
                .borderRadius(14)
                .backgroundColor(this.theme.colors.surfaceContainer)
            }
            .width('100%')
            .padding({ left: 14, right: 14, bottom: 12 })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      if (d.requestHeaders.length > 0) {
        SectionCard({ title: Strings.t(K.requestHeaders) }) {
          Column() {
            ForEach(d.requestHeaders, (h: MitmHeaderLine, index: number) => {
              DetailRowView({ label: h.name, value: this.headerLines([h]) })
            }, (h: MitmHeaderLine, index: number) => 'req' + index.toString() + h.name)
          }
          .width('100%')
        }
      }

      if (d.responseHeaders.length > 0) {
        SectionCard({ title: Strings.t(K.responseHeaders) }) {
          Column() {
            ForEach(d.responseHeaders, (h: MitmHeaderLine, index: number) => {
              DetailRowView({ label: h.name, value: this.headerLines([h]) })
            }, (h: MitmHeaderLine, index: number) => 'res' + index.toString() + h.name)
          }
          .width('100%')
        }
      }

      if (d.actions.length > 0) {
        SectionCard({ title: Strings.t(K.matchedRules) }) {
          Column() {
            ForEach(d.actions, (action: MitmAction, i: number) => {
              DetailRowView({
                label: action.kind + (action.phase !== '' ? ' [' + action.phase + ']' : '') +
                  (action.module !== '' ? ' @' + action.module : ''),
                value: action.detail
              })
            }, (action: MitmAction, i: number) => i.toString() + action.kind)
          }
          .width('100%')
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      this.headerRow()

      if (!this.byConnection) {
        this.searchRow()
      }

      if (!this.capturing) {
        Row() {
          NoticeBanner({ text: Strings.t(K.httpCaptureOff), tone: 'warning' })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 4, bottom: 4 })
      }
      if (this.error !== '') {
        Row() {
          NoticeBanner({ text: this.error, tone: 'error' })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 4, bottom: 4 })
      } else {
        Text(Strings.t(K.httpRequestCount, [this.matched]) +
          '  (held ' + this.held.toString() + ')')
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .padding({ left: 16, right: 16, top: 4, bottom: 4 })
      }

      if (this.empty && !this.loading) {
        EmptyHint({
          title: Strings.t(K.noData),
          description: ''
        })
      }

      List() {
        LazyForEach(this.rows, (row: MitmExchangeSummary) => {
          ListItem() {
            this.exchangeRow(row)
          }
        }, (row: MitmExchangeSummary) => this.snapshot.toString() + ':' + row.id.toString())
      }
      .width('100%')
      .layoutWeight(this.selectedId >= 0 ? 1 : 2)
      .padding({ left: 14, right: 14, top: 4 })
      .scrollBar(BarState.Off)

      if (this.selectedId >= 0) {
        Scroll() {
          Column() {
            this.detailView()
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 4, bottom: 24 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(2)
        .scrollBar(BarState.Auto)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}

/** Small local byte formatter (response sizes in the row trailing column). */
function formatSize(bytes: number): string {
  if (!isFinite(bytes) || bytes <= 0) {
    return '0 B';
  }
  const units: string[] = ['B', 'KB', 'MB', 'GB', 'TB'];
  let value: number = bytes;
  let idx: number = 0;
  while (value >= 1024 && idx < units.length - 1) {
    value = value / 1024;
    idx++;
  }
  return (idx === 0 ? value.toFixed(0) : value.toFixed(2)) + ' ' + units[idx];
}

@Builder
export function mitmExchangesPageBuilder(arg: SubPageArg) {
  MitmExchangesView({ connectionParam: arg.param })
}
