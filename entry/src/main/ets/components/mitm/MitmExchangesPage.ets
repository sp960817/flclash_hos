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
 */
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
  mitmExchangeStatusLabel
} from '../../services/models/MitmModels';
import { ActionButton } from '../common/ActionButton';
import { Glyph } from '../common/Glyph';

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

  @State rows: MitmExchangeSummary[] = [];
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

  aboutToAppear(): void {
    this.byConnection = isNumeric(this.connectionParam);
    void this.reload();
  }

  private async reload(): Promise<void> {
    this.loading = true;
    this.error = '';
    try {
      if (this.byConnection) {
        const list: MitmExchangeList = await MitmApi.exchanges(Number(this.connectionParam));
        this.rows = list.exchanges;
        this.capturing = list.capturing;
        this.matched = list.exchanges.length;
        this.held = list.exchanges.length;
      } else {
        const filter: MitmFilter = new MitmFilter();
        filter.text = this.filterText.trim() !== '' ? this.filterText.trim() : '';
        const answer: MitmQueryAnswer = await MitmApi.query(filter, 64, -1, -1, true);
        this.rows = answer.exchanges;
        this.capturing = answer.capturing;
        this.matched = answer.matched;
        this.held = answer.held;
      }
    } catch (err) {
      this.error = err instanceof Error ? (err as Error).message : String(err);
      this.rows = [];
    } finally {
      this.loading = false;
    }
  }

  private async selectExchange(id: number): Promise<void> {
    this.selectedId = id;
    this.detail = null;
    this.bodyText = '';
    this.bodyTitle = '';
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

  private headerLines(list: MitmHeaderLine[]): string {
    let out: string = '';
    for (const h of list) {
      for (const v of h.values) {
        out += (out !== '' ? '\n' : '') + h.name + ': ' + v;
      }
    }
    return out;
  }

  @Builder
  headerRow() {
    Row({ space: 8 }) {
      Row() {
        Glyph({ icon: $r('app.media.ic_arrow_back'), iconSize: 22, tint: this.theme.colors.onSurface })
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .onClick(() => {
        this.onBack();
      })
      Text(Strings.t(K.httpRequests))
        .fontSize(this.theme.scaled(18))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
      ActionButton({
        label: Strings.t(K.update),
        variant: 'text',
        isEnabled: !this.loading,
        onTap: () => {
          void this.reload();
        }
      })
    }
    .width('100%')
    .padding({ left: 4, right: 12 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  detailView() {
    Column({ space: 6 }) {
      if (this.detailLoading) {
        Text(Strings.t(K.loading))
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      } else if (this.detail !== null) {
        Text(this.detail.summary.method + ' ' + this.detail.summary.url)
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily('monospace')
          .width('100%')
        Text('status ' + mitmExchangeStatusLabel(this.detail.summary) +
          ' · ' + this.detail.summary.duration.toString() + ' ms · ttfb ' + this.detail.ttfb.toString() + ' ms' +
          ' · ' + this.detail.proto + (this.detail.summary.rewritten ? ' · rewritten' : ''))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
        if (this.detail.summary.error !== '') {
          Text(this.detail.summary.error)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
        }
        if (this.detail.route !== null) {
          Text('route: ' + this.detail.route.rule + ' ' + this.detail.route.rulePayload +
            ' → ' + this.detail.route.chains.join(' ← '))
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
        }
        Row({ space: 8 }) {
          ActionButton({
            label: Strings.t(K.requestBody),
            variant: 'tonal',
            isEnabled: !this.bodyLoading,
            onTap: () => {
              void this.loadBody(false);
            }
          })
          ActionButton({
            label: Strings.t(K.responseBody),
            variant: 'tonal',
            isEnabled: !this.bodyLoading,
            onTap: () => {
              void this.loadBody(true);
            }
          })
        }
        if (this.bodyText !== '') {
          Text(this.bodyTitle)
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
          Text(this.bodyText)
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily('monospace')
            .maxLines(14)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        Text('request headers')
          .fontSize(this.theme.scaled(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
        Text(this.headerLines(this.detail.requestHeaders))
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily('monospace')
          .maxLines(8)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.detail.responseHeaders.length > 0) {
          Text('response headers')
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
          Text(this.headerLines(this.detail.responseHeaders))
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily('monospace')
            .maxLines(8)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        ForEach(this.detail.actions, (action: MitmAction, i: number) => {
          Text('action ' + action.kind + (action.phase !== '' ? ' [' + action.phase + ']' : '') +
            (action.module !== '' ? ' @' + action.module : '') + (action.detail !== '' ? ': ' + action.detail : ''))
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily('monospace')
            .width('100%')
        }, (action: MitmAction, i: number) => i.toString() + action.kind)
      } else {
        Text(Strings.t(K.noData))
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 6 }) {
      this.headerRow()

      if (!this.byConnection) {
        Row({ space: 8 }) {
          TextInput({ text: this.filterText, placeholder: Strings.t(K.search) })
            .fontSize(this.theme.scaled(14))
            .fontColor(this.theme.colors.onSurface)
            .placeholderColor(this.theme.colors.outline)
            .backgroundColor(this.theme.colors.surfaceContainer)
            .borderRadius(12)
            .layoutWeight(1)
            .onChange((value: string) => {
              this.filterText = value;
            })
          ActionButton({
            label: Strings.t(K.search),
            variant: 'tonal',
            isEnabled: !this.loading,
            onTap: () => {
              void this.reload();
            }
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
        .alignItems(VerticalAlign.Center)
      }

      if (!this.capturing) {
        Text(Strings.t(K.httpCaptureOff))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.warning)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 16, right: 16 })
          .width('100%')
      }
      if (this.error !== '') {
        Text(this.error)
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.error)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 16, right: 16 })
          .width('100%')
      } else {
        Text(Strings.t(K.httpRequestCount, [this.matched]) +
          '  (held ' + this.held.toString() + ')')
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 16, right: 16 })
          .width('100%')
      }

      if (this.rows.length === 0 && !this.loading) {
        Text(Strings.t(K.noData))
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 16, top: 12 })
      }

      List({ space: 4 }) {
        ForEach(this.rows, (row: MitmExchangeSummary) => {
          ListItem() {
            Row({ space: 8 }) {
              Text(row.method)
                .fontSize(this.theme.scaled(11))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.primary)
                .fontFamily('monospace')
                .width(46)
              Text(mitmExchangeStatusLabel(row))
                .fontSize(this.theme.scaled(11))
                .fontColor(row.status >= 400 || row.error !== '' ? this.theme.colors.error : this.theme.colors.onSurfaceVariant)
                .fontFamily('monospace')
                .width(44)
              Text(row.host + row.path)
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurface)
                .fontFamily('monospace')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(row.duration.toString() + 'ms')
                .fontSize(this.theme.scaled(10))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .borderRadius(10)
            .backgroundColor(this.selectedId === row.id ? this.theme.colors.surfaceContainerHigh : this.theme.colors.surface)
            .onClick(() => {
              void this.selectExchange(row.id);
            })
          }
        }, (row: MitmExchangeSummary) => row.id.toString() + ':' + row.status.toString() + ':' + row.pending.toString())
      }
      .width('100%')
      .layoutWeight(this.selectedId >= 0 ? 1 : 2)
      .padding({ left: 12, right: 12 })
      .scrollBar(BarState.Off)

      if (this.selectedId >= 0) {
        Scroll() {
          Column() {
            this.detailView()
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 16 })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(2)
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}

@Builder
export function mitmExchangesPageBuilder(arg: SubPageArg) {
  MitmExchangesView({ connectionParam: arg.param })
}
