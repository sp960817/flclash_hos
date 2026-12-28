/**
 * HTTP exchange detail (FlClash features/connection/mitm_exchange_detail.dart,
 * mitm_body.dart): mitm.exchange {id} summary, route, actions, request /
 * response headers and mitm.body {id, response} (base64 → text).
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { formatBytes } from '../../services/Models';
import {
  HeaderLine,
  MitmAction,
  MitmExchangeDetail,
  MitmRouteNote,
  isSuccessStatus
} from '../../services/models/RequestsModels';
import { RequestsState } from '../../services/state/RequestsState';
import { Glyph } from '../common/Glyph';
import { clamp, copyText, formatDuration } from './Format';

@Component
export struct ExchangeDetail {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;
  private state: RequestsState = RequestsState.get();

  private detail(): MitmExchangeDetail | null {
    return this.rev >= 0 ? this.state.exchangeDetail : null;
  }

  private headerTitle(): string {
    const d = this.detail();
    if (d === null) {
      return 'HTTP';
    }
    return d.summary.method + ' ' + d.summary.host + d.summary.path;
  }

  private statusText(): string {
    const d = this.detail();
    if (d === null) {
      return '';
    }
    if (d.summary.pending) {
      return '…';
    }
    if (d.summary.error !== '') {
      return d.summary.error;
    }
    if (d.summary.status > 0) {
      return d.summary.status.toString() + (d.reason !== '' ? ' ' + d.reason : '');
    }
    return '';
  }

  private statusColor(): string {
    const d = this.detail();
    if (d === null) {
      return this.theme.colors.onSurfaceVariant;
    }
    if (d.summary.error !== '') {
      return this.theme.colors.error;
    }
    if (d.summary.status === 0) {
      return this.theme.colors.onSurfaceVariant;
    }
    return isSuccessStatus(d.summary.statusClass, d.summary.status) ? this.theme.colors.success : this.theme.colors.error;
  }

  private copyText(): string {
    const d = this.detail();
    if (d === null) {
      return '';
    }
    return d.summary.method + ' ' + d.summary.url;
  }

  @Builder
  row(label: string, value: string, danger: boolean = false) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(this.theme.scaled(12))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width(108)
      Text(value === '' ? '-' : value)
        .fontSize(this.theme.scaled(13))
        .fontColor(danger ? this.theme.colors.error : this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .copyOption(CopyOptions.LocalDevice)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ top: 5, bottom: 5 })
  }

  @Builder
  sectionTitle(title: string) {
    Text(title)
      .fontSize(this.theme.scaled(13))
      .fontWeight(FontWeight.Medium)
      .fontColor(this.theme.colors.primary)
      .fontFamily(this.theme.fontFamily)
      .width('100%')
      .padding({ top: 12, bottom: 4 })
  }

  @Builder
  headerLines(title: string, lines: HeaderLine[]) {
    Column() {
      this.sectionTitle(title)
      ForEach(lines, (h: HeaderLine) => {
        Row({ space: 8 }) {
          Text(h.name)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width(120)
          Text(h.value)
            .fontSize(12)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .copyOption(CopyOptions.LocalDevice)
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding({ top: 3, bottom: 3 })
      }, (h: HeaderLine) => h.name + ':' + h.value)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  detailBody(d: MitmExchangeDetail) {
    Column() {
      this.sectionTitle(Strings.t(K.connectionInfo))
      this.row(Strings.t(K.method), d.summary.method)
      this.row(Strings.t(K.url), d.summary.url)
      if (d.originalUrl !== '' && d.originalUrl !== d.summary.url) {
        this.row(Strings.t(K.connectionPath), d.originalUrl)
      }
      this.row(Strings.t(K.status), this.statusText())
      this.row(Strings.t(K.host), d.summary.host)
      this.row(Strings.t(K.destination), d.summary.path)
      this.row(Strings.t(K.time), formatDuration(d.summary.duration) +
        (d.ttfb > 0 ? ' · TTFB ' + formatDuration(d.ttfb) : ''))
      this.row(Strings.t(K.upload), formatBytes(d.summary.requestSize))
      this.row(Strings.t(K.download), formatBytes(d.summary.responseSize))
      if (d.summary.contentType !== '') {
        this.row(Strings.t(K.content), d.summary.contentType + (d.summary.kind !== '' ? ' · ' + d.summary.kind : ''))
      }
      if (d.proto !== '') {
        this.row(Strings.t(K.connection), d.proto + (d.connection !== '' ? ' · ' + d.connection : ''))
      }
      this.row(Strings.t(K.start), d.summary.start)
      if (d.summary.app !== undefined) {
        this.row(Strings.t(K.process), d.summary.app.process +
          (d.summary.app.uid !== undefined ? ' · uid ' + d.summary.app.uid.toString() : ''))
        if (d.summary.app.processPath !== '') {
          this.row(Strings.t(K.connectionPath), d.summary.app.processPath)
        }
      }
      if (d.summary.rewritten || d.summary.answer !== '') {
        this.row(Strings.t(K.connectionInfo), (d.summary.rewritten ? 'rewritten' : '') +
          (d.summary.answer !== '' ? ' · ' + d.summary.answer : '') +
          (d.summary.actionKinds.length > 0 ? ' · ' + d.summary.actionKinds.join(', ') : ''))
      }

      if (d.route !== undefined) {
        this.routeSection(d.route as MitmRouteNote)
      }
      if (d.actions.length > 0) {
        this.sectionTitle(Strings.t(K.action))
        ForEach(d.actions, (a: MitmAction, index: number) => {
          this.row(a.kind + (a.phase !== '' ? ' / ' + a.phase : ''),
            (a.module !== '' ? a.module + ' · ' : '') + a.detail, false)
        }, (a: MitmAction, index: number) => index.toString() + a.kind + a.detail)
      }

      if (d.requestHeader.length > 0) {
        this.headerLines(Strings.t(K.copyRequest), d.requestHeader)
      }
      if (d.responseHeader.length > 0) {
        this.headerLines(Strings.t(K.copyResponse), d.responseHeader)
      }

      this.sectionTitle(Strings.t(K.httpBodyImage))
      Row({ space: 8 }) {
        Text(Strings.t(K.copyRequest))
          .fontSize(12)
          .fontColor(this.state.bodyResponse || !this.state.bodyLoaded ? this.theme.colors.primary : this.theme.colors.onPrimary)
          .backgroundColor(this.state.bodyResponse || !this.state.bodyLoaded ? this.theme.colors.surfaceContainer : this.theme.colors.primary)
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(14)
          .onClick(() => {
            this.state.loadExchangeBody(false).catch(() => {
              // bodyError shown below
            });
          })
        Text(Strings.t(K.copyResponse))
          .fontSize(12)
          .fontColor(this.state.bodyResponse && this.state.bodyLoaded ? this.theme.colors.onPrimary : this.theme.colors.primary)
          .backgroundColor(this.state.bodyResponse && this.state.bodyLoaded ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(14)
          .onClick(() => {
            this.state.loadExchangeBody(true).catch(() => {
              // bodyError shown below
            });
          })
        if (this.state.bodyLoading) {
          Text('…')
            .fontSize(13)
            .fontColor(this.theme.colors.onSurfaceVariant)
        }
      }
      .width('100%')
      .padding({ top: 4, bottom: 4 })

      if (this.state.bodyError !== '') {
        this.row(Strings.t(K.error), this.state.bodyError, false)
      }
      if (this.state.bodyLoaded) {
        if (this.state.bodyTruncated) {
          Text('Truncated')
            .fontSize(11)
            .fontColor(this.theme.colors.warning)
            .fontFamily(this.theme.fontFamily)
            .padding({ top: 2, bottom: 2 })
        }
        Text(this.state.bodyText === '' ? Strings.t(K.noData) : clamp(this.state.bodyText, 20000))
          .fontSize(11)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .copyOption(CopyOptions.LocalDevice)
          .width('100%')
          .padding(10)
          .borderRadius(10)
          .backgroundColor(this.theme.colors.surfaceContainer)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  routeSection(route: MitmRouteNote) {
    Column() {
      this.sectionTitle(Strings.t(K.rule))
      this.row(Strings.t(K.rule), route.rule)
      if (route.rulePayload !== '') {
        this.row(Strings.t(K.condition), route.rulePayload)
      }
      this.row(Strings.t(K.connection), route.chains.length > 0 ? route.chains.join(' → ') : '-')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      if (this.rev >= 0) {
        Row({ space: 6 }) {
          Row() {
            Glyph({ icon: $r('app.media.ic_arrow_back'), iconSize: 22, tint: this.theme.colors.onSurface })
          }
          .width(40)
          .height(40)
          .justifyContent(FlexAlign.Center)
          .borderRadius(20)
          .onClick(() => {
            this.state.closeExchange();
          })
          Column({ space: 2 }) {
            Text(this.headerTitle())
              .fontSize(this.theme.scaled(15))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.detail() !== null ? this.statusText() : (this.state.exchangeError !== '' ? this.state.exchangeError : '…'))
              .fontSize(11)
              .fontColor(this.statusColor())
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Text(Strings.t(K.copy))
            .fontSize(12)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor(this.theme.colors.surfaceContainer)
            .onClick(() => {
              copyText(this.copyText());
            })
        }
        .width('100%')
        .padding({ left: 8, right: 14, top: 6, bottom: 6 })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column() {
            // ForEach([rev]) re-creates the body whenever RequestsState changes.
            ForEach([this.rev], (rv: number) => {
              if (this.state.exchangeLoading) {
                Text('…')
                  .fontSize(this.theme.scaled(14))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .padding({ top: 24, bottom: 24 })
              } else if (this.detail() !== null) {
                this.detailBody(this.detail() as MitmExchangeDetail)
              } else {
                Text(this.state.exchangeError !== '' ? this.state.exchangeError : Strings.t(K.noData))
                  .fontSize(this.theme.scaled(14))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .padding({ top: 24, bottom: 24 })
              }
            }, (rv: number) => 'exchange-detail-' + rv.toString())
          }
          .width('100%')
          .padding({ left: 14, right: 14, bottom: 24 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .align(Alignment.TopStart)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
    .alignItems(HorizontalAlign.Start)
  }
}
