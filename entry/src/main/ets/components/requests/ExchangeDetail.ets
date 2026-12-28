/**
 * HTTP exchange detail (FlClash features/connection/mitm_exchange_detail.dart,
 * mitm_body.dart): mitm.exchange {id} summary, route, actions, request /
 * response headers and mitm.body {id, response} (base64 → text).
 *
 * Visual layout follows FlClash v0.9.7: DetailHeader (method LabelWell, path
 * title, outcome tonal labels, copy action) and SectionCard groups for basic
 * info, route, timing (TimingCardView), matched rules, headers and body.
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
import { LoadingRow } from '../common/LoadingRow';
import { clamp, copyText, formatDuration } from './Format';
import {
  DetailRowView,
  EmptyHint,
  RecordWell,
  SectionCard,
  TimingCardView,
  ToneLabel,
  httpStatusColor,
  millisText
} from './RecordsUi';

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
    return d.summary.path !== '' ? d.summary.path : d.summary.url;
  }

  private headerMethod(): string {
    const d = this.detail();
    return d !== null && d.summary.method !== '' ? d.summary.method : 'HTTP';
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
    return httpStatusColor(this.theme, d.summary.status);
  }

  private statusTone(): string {
    const d = this.detail();
    if (d === null) {
      return 'neutral';
    }
    if (d.summary.error !== '') {
      return 'error';
    }
    if (d.summary.status === 0) {
      return 'neutral';
    }
    return isSuccessStatus(d.summary.statusClass, d.summary.status) ? 'success' : 'error';
  }

  private copyText(): string {
    const d = this.detail();
    if (d === null) {
      return '';
    }
    return d.summary.method + ' ' + d.summary.url;
  }

  // ---- builders ------------------------------------------------------------

  @Builder
  headerLines(title: string, lines: HeaderLine[]) {
    SectionCard({ title: title }) {
      Column() {
        ForEach(lines, (h: HeaderLine) => {
          DetailRowView({ label: h.name, value: h.value })
        }, (h: HeaderLine) => h.name + ':' + h.value)
      }
      .width('100%')
    }
  }

  @Builder
  routeSection(route: MitmRouteNote) {
    SectionCard({ title: Strings.t(K.rule) }) {
      Column() {
        DetailRowView({ label: Strings.t(K.rule), value: route.rule })
        if (route.rulePayload !== '') {
          DetailRowView({ label: Strings.t(K.condition), value: route.rulePayload })
        }
        DetailRowView({
          label: Strings.t(K.connection),
          value: route.chains.length > 0 ? route.chains.join(' → ') : '-'
        })
      }
      .width('100%')
    }
  }

  @Builder
  detailBody(d: MitmExchangeDetail) {
    Column({ space: 12 }) {
      SectionCard({ title: Strings.t(K.basicInfo) }) {
        Column() {
          DetailRowView({ label: Strings.t(K.url), value: d.summary.url, stacked: true })
          if (d.originalUrl !== '' && d.originalUrl !== d.summary.url) {
            DetailRowView({ label: Strings.t(K.originalUrl), value: d.originalUrl, stacked: true })
          }
          DetailRowView({ label: Strings.t(K.method), value: d.summary.method })
          if (d.proto !== '') {
            DetailRowView({ label: Strings.t(K.protocol), value: d.proto })
          }
          DetailRowView({
            label: Strings.t(K.status),
            value: this.statusText(),
            valueColor: this.statusColor(),
            copyable: false
          })
          if (d.summary.error !== '') {
            DetailRowView({ label: Strings.t(K.error), value: d.summary.error, danger: true, stacked: true })
          }
          DetailRowView({ label: Strings.t(K.host), value: d.summary.host })
          DetailRowView({ label: Strings.t(K.destination), value: d.summary.path })
          DetailRowView({
            label: Strings.t(K.time),
            value: formatDuration(d.summary.duration) +
              (d.ttfb > 0 ? ' · TTFB ' + formatDuration(d.ttfb) : '')
          })
          DetailRowView({ label: Strings.t(K.upload), value: formatBytes(d.summary.requestSize) })
          DetailRowView({ label: Strings.t(K.download), value: formatBytes(d.summary.responseSize) })
          if (d.summary.contentType !== '') {
            DetailRowView({
              label: Strings.t(K.content),
              value: d.summary.contentType + (d.summary.kind !== '' ? ' · ' + d.summary.kind : '')
            })
          }
          if (d.connection !== '') {
            DetailRowView({ label: Strings.t(K.connection), value: d.connection })
          }
          DetailRowView({ label: Strings.t(K.start), value: d.summary.start })
          if (d.summary.app !== undefined) {
            DetailRowView({
              label: Strings.t(K.process),
              value: d.summary.app.process +
                (d.summary.app.uid !== undefined ? ' · uid ' + d.summary.app.uid.toString() : '')
            })
            if (d.summary.app.processPath !== '') {
              DetailRowView({
                label: Strings.t(K.connectionPath),
                value: d.summary.app.processPath,
                stacked: true
              })
            }
          }
          if (d.summary.rewritten || d.summary.answer !== '') {
            DetailRowView({
              label: Strings.t(K.connectionInfo),
              value: (d.summary.rewritten ? Strings.t(K.httpRewritten) : '') +
                (d.summary.answer !== '' ? (d.summary.rewritten ? ' · ' : '') + d.summary.answer : '') +
                (d.summary.actionKinds.length > 0 ? ' · ' + d.summary.actionKinds.join(', ') : '')
            })
          }
        }
        .width('100%')
      }

      if (d.route !== undefined) {
        this.routeSection(d.route as MitmRouteNote)
      }

      if (!d.summary.pending && d.summary.duration > 0) {
        SectionCard({ title: Strings.t(K.httpTiming) }) {
          Column() {
            TimingCardView({ waiting: d.ttfb, total: d.summary.duration })
          }
          .width('100%')
          .padding(10)
        }
      }

      if (d.actions.length > 0) {
        SectionCard({ title: Strings.t(K.matchedRules) }) {
          Column() {
            ForEach(d.actions, (a: MitmAction, index: number) => {
              Row({ space: 8 }) {
                Column({ space: 4 }) {
                  Text(a.kind + (a.phase !== '' ? ' / ' + a.phase : ''))
                    .fontSize(this.theme.scaled(13))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.theme.colors.onSurface)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Row({ space: 6 }) {
                    if (a.module !== '') {
                      ToneLabel({ label: a.module, tone: 'neutral' })
                    }
                    Text(a.detail)
                      .fontSize(this.theme.scaled(12))
                      .fontColor(this.theme.colors.onSurfaceVariant)
                      .fontFamily(this.theme.fontFamily)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 9, bottom: 9 })
            }, (a: MitmAction, index: number) => index.toString() + a.kind + a.detail)
          }
          .width('100%')
        }
      }

      if (d.requestHeader.length > 0) {
        this.headerLines(Strings.t(K.requestHeaders), d.requestHeader)
      }
      if (d.responseHeader.length > 0) {
        this.headerLines(Strings.t(K.responseHeaders), d.responseHeader)
      }

      SectionCard({ title: Strings.t(K.httpBodyImage) }) {
        Column() {
          Row({ space: 8 }) {
            Text(Strings.t(K.requestBody))
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.state.bodyLoaded && !this.state.bodyResponse ?
                this.theme.colors.onPrimary : this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .padding({ left: 14, right: 14, top: 8, bottom: 8 })
              .borderRadius(16)
              .backgroundColor(this.state.bodyLoaded && !this.state.bodyResponse ?
                this.theme.colors.primary : this.theme.colors.surfaceContainer)
              .onClick(() => {
                this.state.loadExchangeBody(false).catch(() => {
                  // bodyError shown below
                });
              })
            Text(Strings.t(K.responseBody))
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.state.bodyLoaded && this.state.bodyResponse ?
                this.theme.colors.onPrimary : this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .padding({ left: 14, right: 14, top: 8, bottom: 8 })
              .borderRadius(16)
              .backgroundColor(this.state.bodyLoaded && this.state.bodyResponse ?
                this.theme.colors.primary : this.theme.colors.surfaceContainer)
              .onClick(() => {
                this.state.loadExchangeBody(true).catch(() => {
                  // bodyError shown below
                });
              })
            if (this.state.bodyLoading) {
              Text('…')
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
            }
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 10, bottom: 6 })
          .alignItems(VerticalAlign.Center)

          if (this.state.bodyError !== '') {
            DetailRowView({
              label: Strings.t(K.error),
              value: this.state.bodyError,
              danger: true,
              stacked: true
            })
          }
          if (this.state.bodyLoaded) {
            if (this.state.bodyTruncated) {
              Text(Strings.t(K.httpBodyTruncated))
                .fontSize(this.theme.scaled(11))
                .fontColor(this.theme.colors.warning)
                .fontFamily(this.theme.fontFamily)
                .width('100%')
                .padding({ left: 14, right: 14, top: 2, bottom: 4 })
            }
            Column() {
              Text(this.state.bodyText === '' ? Strings.t(K.noData) : clamp(this.state.bodyText, 20000))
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
            .padding({ left: 14, right: 14, top: 4, bottom: 12 })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      if (this.rev >= 0) {
        Row({ space: 10 }) {
          Stack({ alignContent: Alignment.Center }) {
            Glyph({ icon: $r('app.media.ic_arrow_back'), iconSize: 22, tint: this.theme.colors.onSurface })
          }
          .width(40)
          .height(40)
          .borderRadius(20)
          .backgroundColor(this.theme.colors.surface)
          .onClick(() => {
            this.state.closeExchange();
          })

          RecordWell({ label: this.headerMethod(), wellSize: 44 })

          Column({ space: 4 }) {
            Text(this.headerTitle())
              .fontSize(this.theme.scaled(17))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Row({ space: 6 }) {
              if (this.detail() !== null) {
                ToneLabel({ label: this.statusText(), tone: this.statusTone() })
              } else {
                ToneLabel({
                  label: this.state.exchangeError !== '' ? this.state.exchangeError : '…',
                  tone: this.state.exchangeError !== '' ? 'error' : 'neutral'
                })
              }
              if (this.detail() !== null) {
                ToneLabel({
                  label: millisText((this.detail() as MitmExchangeDetail).summary.duration),
                  tone: 'neutral'
                })
                if ((this.detail() as MitmExchangeDetail).summary.rewritten) {
                  ToneLabel({ label: Strings.t(K.httpRewritten), tone: 'neutral' })
                }
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(Strings.t(K.copy))
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius(16)
            .backgroundColor(this.theme.colors.surface)
            .onClick(() => {
              copyText(this.copyText());
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 10, bottom: 8 })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column() {
            // ForEach([rev]) re-creates the body whenever RequestsState changes.
            ForEach([this.rev], (rv: number) => {
              if (this.state.exchangeLoading) {
                LoadingRow({ label: '' })
              } else if (this.detail() !== null) {
                this.detailBody(this.detail() as MitmExchangeDetail)
              } else {
                EmptyHint({
                  title: this.state.exchangeError !== '' ? this.state.exchangeError : Strings.t(K.noData),
                  description: ''
                })
              }
            }, (rv: number) => 'exchange-detail-' + rv.toString())
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: 24 })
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
