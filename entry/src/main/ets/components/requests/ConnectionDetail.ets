/**
 * Connection detail (FlClash features/connection/tracker_*.dart, detail_tabs.dart).
 * Shown by RequestsView as a full-screen overlay over the list: back bar,
 * tabs Info | HTTP | Related, metadata / chains / rule / timing / process,
 * mitm.exchanges {connection} for the HTTP tab, and connections of the same
 * run related to this one.
 *
 * Visual layout mirrors FlClash v0.9.7: DetailHeader (record well + name +
 * tonal labels + actions), segmented DetailTabs, and SectionCard groups with
 * a path rail (TrackerPathSection), traffic FigureCards and tabular DetailRows.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { formatBytes } from '../../services/Models';
import { ConnectionInfo, ConnectionTiming, RuleEntry } from '../../services/models/CoreModels';
import {
  ConnRecord,
  MitmExchangeSummary,
  connEndReasonKey,
  connHost,
  connIsFailed,
  relatedConnections
} from '../../services/models/RequestsModels';
import { RequestsState } from '../../services/state/RequestsState';
import { SegmentedControl } from '../common/SegmentedControl';
import { Glyph } from '../common/Glyph';
import { LoadingRow } from '../common/LoadingRow';
import { clockHms, formatDuration, hostPort } from './Format';
import {
  DetailRowView,
  EmptyHint,
  FigureCardView,
  RecordWell,
  SectionCard,
  ToneLabel,
  httpStatusColor,
  initialOf,
  lifetimeText,
  millisText,
  series2Color,
  toneBg,
  withAlpha
} from './RecordsUi';

class TimingPoint {
  label: string = '';
  offset: number = 0;

  constructor(label: string, offset: number) {
    this.label = label;
    this.offset = offset;
  }
}

class PathStep {
  title: string = '';
  subtitle: string = '';
  label: string = '';
  last: boolean = false;
  mark: string = 'step'; // 'start' | 'step' | 'end' | 'error'
}

function timingPoints(t: ConnectionTiming): TimingPoint[] {
  const out: TimingPoint[] = [];
  const base = t.accepted;
  if (t.dnsStart !== undefined) {
    out.push(new TimingPoint('DNS start', t.dnsStart - base));
  }
  if (t.dnsEnd !== undefined) {
    out.push(new TimingPoint('DNS end', t.dnsEnd - base));
  }
  if (t.routed !== undefined) {
    out.push(new TimingPoint('Routed', t.routed - base));
  }
  if (t.dialStart !== undefined) {
    out.push(new TimingPoint('Dial start', t.dialStart - base));
  }
  if (t.connected !== undefined) {
    out.push(new TimingPoint('Connected', t.connected - base));
  }
  if (t.tls !== undefined) {
    out.push(new TimingPoint('TLS', t.tls - base));
  }
  if (t.targetTls !== undefined) {
    out.push(new TimingPoint('Target TLS', t.targetTls - base));
  }
  if (t.dialEnd !== undefined) {
    out.push(new TimingPoint('Dial end', t.dialEnd - base));
  }
  if (t.decrypted !== undefined) {
    out.push(new TimingPoint('Decrypted', t.decrypted - base));
  }
  return out;
}

@Component
export struct ConnectionDetail {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  /** Bumped by RequestsView on every store change so this overlay re-renders. */
  @Prop rev: number = 0;
  @State tab: string = 'info';
  private state: RequestsState = RequestsState.get();

  aboutToAppear(): void {
    this.state.ensureRules().catch(() => {
      // rule lookup is best effort
    });
  }

  private rec(): ConnRecord | null {
    return this.state.recordById(this.state.selectedConnId);
  }

  /** rev-gated view (registered as a partial-update dependency on `rev`). */
  private recOrNull(): ConnRecord | null {
    return this.rev >= 0 ? this.rec() : null;
  }

  private tabOptions(): string[] {
    return [Strings.t(K.connectionInfo), 'HTTP', Strings.t(K.connections)];
  }

  private tabValues(): string[] {
    return ['info', 'http', 'related'];
  }

  private onTab(value: string): void {
    this.tab = value;
    const rec = this.rec();
    if (value === 'http' && rec !== null) {
      this.state.loadConnExchanges(rec.info.id).catch(() => {
        // shown as empty list
      });
    }
  }

  private ruleLookupText(info: ConnectionInfo): string {
    const entry: RuleEntry | null = this.state.ruleEntryAt(info.ruleIndex);
    if (entry === null) {
      return '';
    }
    return entry.type + '(' + entry.payload + ') → ' + entry.target;
  }

  private statusText(rec: ConnRecord): string {
    if (rec.status === 'active') {
      return Strings.t(K.connectionsActive);
    }
    return Strings.t(K.connectionClosed);
  }

  private statusTone(rec: ConnRecord): string {
    if (rec.status === 'active') {
      return 'success';
    }
    return connIsFailed(rec) ? 'error' : 'neutral';
  }

  private endText(rec: ConnRecord): string {
    if (rec.status === 'active') {
      return '';
    }
    const key = connEndReasonKey(rec.endReason);
    let text = key !== '' ? Strings.t(key) : rec.endReason;
    if (rec.endMessage !== '') {
      text = text + ' · ' + rec.endMessage;
    }
    return text;
  }

  private related(): ConnRecord[] {
    return relatedConnections(this.state.records, this.state.selectedConnId);
  }

  private durationOf(rec: ConnRecord): number {
    return rec.closedAt > 0 ? rec.closedAt - rec.info.start : Date.now() - rec.info.start;
  }

  private wellLabel(rec: ConnRecord): string {
    const p = rec.info.process;
    if (p !== undefined && p.trim() !== '') {
      return initialOf(p);
    }
    return initialOf(connHost(rec.info));
  }

  private titleOf(rec: ConnRecord): string {
    return hostPort(connHost(rec.info), rec.info.destinationPort);
  }

  // ---- path rail -----------------------------------------------------------

  private pathSteps(rec: ConnRecord): PathStep[] {
    const info = rec.info;
    const out: PathStep[] = [];
    const failed: boolean = connIsFailed(rec);
    if ((info.process !== undefined && info.process !== '') || (info.uid !== undefined && info.uid !== 0)) {
      const step = new PathStep();
      step.title = info.process !== undefined && info.process !== '' ? info.process : (info.uid as number).toString();
      step.subtitle = Strings.t(K.process);
      step.label = info.uid !== undefined && info.uid !== 0 ? Strings.t(K.processUid, [info.uid]) : '';
      step.mark = 'start';
      out.push(step);
    }
    const ruleStep = new PathStep();
    ruleStep.title = info.rule === '' ? '-' : (info.rulePayload !== '' ? info.rule + ',' + info.rulePayload : info.rule);
    ruleStep.subtitle = Strings.t(K.rule);
    ruleStep.mark = info.chains.length === 0 ? (failed ? 'error' : 'end') : 'step';
    out.push(ruleStep);
    const hops: string[] = [];
    for (let i = info.chains.length - 1; i >= 0; i--) {
      hops.push(info.chains[i]);
    }
    for (let i = 0; i < hops.length; i++) {
      const step = new PathStep();
      step.title = hops[i];
      step.subtitle = Strings.t(K.proxyNode);
      const last = i === hops.length - 1;
      step.last = last;
      step.mark = last ? (failed ? 'error' : 'end') : 'step';
      out.push(step);
    }
    if (out.length > 0) {
      out[out.length - 1].last = true;
    }
    return out;
  }

  // ---- builders ------------------------------------------------------------

  @Builder
  pathRow(step: PathStep) {
    Row({ space: 4 }) {
      Column({ space: 0 }) {
        if (step.mark === 'end' || step.mark === 'error') {
          Column()
            .width(11)
            .height(11)
            .borderRadius(6)
            .backgroundColor(step.mark === 'error' ? this.theme.colors.error : this.theme.colors.primary)
        } else {
          Column()
            .width(11)
            .height(11)
            .borderRadius(6)
            .border({ width: 1.7, color: this.theme.colors.outline })
            .backgroundColor(this.theme.colors.surface)
        }
        if (!step.last) {
          Column()
            .width(1.5)
            .height(28)
            .backgroundColor(withAlpha(this.theme.colors.onSurfaceVariant, '33'))
        }
      }
      .width(16)
      .alignItems(HorizontalAlign.Center)
      .padding({ top: 13 })

      Column({ space: 3 }) {
        Text(step.title)
          .fontSize(this.theme.scaled(14))
          .fontWeight(step.mark === 'end' ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Row({ space: 6 }) {
          Text(step.subtitle)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
          if (step.label !== '') {
            ToneLabel({ label: step.label, tone: 'neutral' })
          }
        }
        .alignItems(VerticalAlign.Center)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .padding({ top: 8, bottom: 8 })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: 10, right: 14 })
  }

  @Builder
  infoTab(rec: ConnRecord) {
    Column({ space: 12 }) {
      if (rec.info.failure !== undefined) {
        SectionCard({ title: Strings.t(K.connectionsFailed) }) {
          Column() {
            DetailRowView({
              label: rec.info.failure.kind,
              value: rec.info.failure.message,
              danger: true,
              stacked: true
            })
          }
          .width('100%')
        }
      }

      SectionCard({ title: Strings.t(K.connectionPath) }) {
        Column() {
          ForEach(this.pathSteps(rec), (step: PathStep) => {
            this.pathRow(step)
          }, (step: PathStep, index: number) => 'path' + index.toString() + step.title + step.mark)

          Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5).margin({ left: 14, right: 14 })

          DetailRowView({ label: Strings.t(K.rule), value: rec.info.rule })
          if (rec.info.rulePayload !== '') {
            DetailRowView({ label: Strings.t(K.condition), value: rec.info.rulePayload })
          }
          if (rec.info.ruleIndex !== undefined) {
            DetailRowView({ label: Strings.t(K.connectionRuleIndex, [rec.info.ruleIndex]), value: rec.info.ruleIndex.toString() })
            if (this.ruleLookupText(rec.info) !== '') {
              DetailRowView({ label: Strings.t(K.rules), value: this.ruleLookupText(rec.info), stacked: true })
            }
          }
          DetailRowView({
            label: Strings.t(K.connection),
            value: rec.info.chains.length > 0 ? rec.info.chains.join(' → ') : '-'
          })
          if (rec.info.providerChains !== undefined && rec.info.providerChains.length > 0) {
            DetailRowView({
              label: Strings.t(K.connection),
              value: rec.info.providerChains.join(' → ')
            })
          }
          if (rec.info.specialRules !== undefined) {
            DetailRowView({
              label: Strings.t(K.connectionInfo),
              value: rec.info.specialRules + (rec.info.specialProxy !== undefined ? ' → ' + rec.info.specialProxy : '')
            })
          }
          if (rec.info.rematchName !== undefined) {
            DetailRowView({ label: Strings.t(K.connection), value: rec.info.rematchName })
          }
        }
        .width('100%')
      }

      SectionCard({ title: Strings.t(K.connectionStats) }) {
        Column() {
          Row({ space: 8 }) {
            Column() {
              FigureCardView({
                label: Strings.t(K.download),
                figure: formatBytes(rec.info.download),
                dotColor: this.theme.colors.primary
              })
            }
            .layoutWeight(1)
            Column() {
              FigureCardView({
                label: Strings.t(K.upload),
                figure: formatBytes(rec.info.upload),
                dotColor: series2Color(this.theme)
              })
            }
            .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 6 })

          DetailRowView({ label: Strings.t(K.start), value: clockHms(rec.info.start) })
          DetailRowView({ label: Strings.t(K.duration), value: formatDuration(this.durationOf(rec)) })
          DetailRowView({
            label: Strings.t(K.status),
            value: this.statusText(rec) + (this.endText(rec) !== '' ? ' · ' + this.endText(rec) : ''),
            danger: connIsFailed(rec)
          })
          if (rec.info.failure !== undefined) {
            DetailRowView({
              label: Strings.t(K.error),
              value: rec.info.failure.kind + ': ' + rec.info.failure.message,
              danger: true
            })
          }
        }
        .width('100%')
      }

      SectionCard({ title: Strings.t(K.address) }) {
        Column() {
          DetailRowView({ label: Strings.t(K.host), value: connHost(rec.info) })
          if (rec.info.destinationIp !== undefined) {
            DetailRowView({ label: Strings.t(K.destination), value: hostPort(rec.info.destinationIp, rec.info.destinationPort) })
          }
          if (rec.info.remoteDestination !== undefined) {
            DetailRowView({ label: Strings.t(K.remoteDestination), value: rec.info.remoteDestination })
          }
          DetailRowView({
            label: Strings.t(K.source),
            value: hostPort(rec.info.sourceIp, rec.info.sourcePort) +
              (rec.info.sourceAsn !== undefined ? ' · ' + rec.info.sourceAsn : '') +
              (rec.info.sourceGeoIp !== undefined && rec.info.sourceGeoIp.length > 0 ?
                ' · ' + rec.info.sourceGeoIp.join(', ') : '')
          })
          DetailRowView({ label: Strings.t(K.network), value: rec.info.network + ' · ' + rec.info.inboundType })
          if (rec.info.inboundName !== undefined) {
            DetailRowView({ label: Strings.t(K.inbound), value: rec.info.inboundName })
          }
          if (rec.info.inboundUser !== undefined) {
            DetailRowView({ label: Strings.t(K.connection), value: rec.info.inboundUser })
          }
          if (rec.info.dnsMode !== undefined) {
            DetailRowView({ label: Strings.t(K.dnsMode), value: rec.info.dnsMode })
          }
          if (rec.info.destinationGeoIp !== undefined && rec.info.destinationGeoIp.length > 0) {
            DetailRowView({ label: Strings.t(K.destinationGeoIP), value: rec.info.destinationGeoIp.join(' ') })
          }
          if (rec.info.destinationAsn !== undefined && rec.info.destinationAsn !== '') {
            DetailRowView({ label: Strings.t(K.destinationIPASN), value: rec.info.destinationAsn })
          }
          if (rec.info.process !== undefined) {
            DetailRowView({
              label: Strings.t(K.process),
              value: rec.info.process + (rec.info.uid !== undefined ? ' · uid ' + rec.info.uid.toString() : '')
            })
          }
          if (rec.info.processPath !== undefined) {
            DetailRowView({ label: Strings.t(K.connectionPath), value: rec.info.processPath, stacked: true })
          }
        }
        .width('100%')
      }

      if (rec.info.timing !== undefined) {
        SectionCard({ title: Strings.t(K.time) }) {
          Column() {
            ForEach(timingPoints(rec.info.timing as ConnectionTiming), (p: TimingPoint) => {
              DetailRowView({ label: p.label, value: '+' + p.offset.toString() + ' ms', mono: true })
            }, (p: TimingPoint) => p.label + p.offset.toString())
          }
          .width('100%')
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  httpTab(rec: ConnRecord) {
    Column() {
      if (!rec.info.mitm) {
        EmptyHint({
          title: Strings.t(K.mitm) + ': ' + Strings.t(K.noData),
          description: ''
        })
      } else if (this.state.connExchangesLoading && this.state.connExchanges.length === 0) {
        LoadingRow({ label: '' })
      } else if (this.state.connExchanges.length === 0) {
        EmptyHint({ title: Strings.t(K.noData), description: '' })
      } else {
        ForEach(this.state.connExchanges, (ex: MitmExchangeSummary) => {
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
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Column({ space: 2 }) {
              Text(ex.pending ? '…' : (ex.status > 0 ? ex.status.toString() :
                (ex.error !== '' ? Strings.t(K.connectionsFailed) : '-')))
                .fontSize(this.theme.scaled(13))
                .fontWeight(FontWeight.Medium)
                .fontColor(ex.error !== '' || ex.status >= 400 ? this.theme.colors.error :
                  httpStatusColor(this.theme, ex.status))
                .fontFamily(this.theme.fontFamily)
              Text(ex.pending ? '—' : formatBytes(ex.responseSize))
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
          .backgroundColor(this.theme.colors.surface)
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.state.openExchange(ex.id).catch(() => {
              // exchange overlay shows the error
            });
          })
        }, (ex: MitmExchangeSummary) => ex.id.toString() + ':' + ex.status.toString() + ':' + ex.duration.toString())
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  relatedTab() {
    Column() {
      if (this.related().length === 0) {
        EmptyHint({ title: Strings.t(K.noData), description: '' })
      }
      ForEach(this.related(), (r: ConnRecord) => {
        Row({ space: 10 }) {
          RecordWell({ label: initialOf(connHost(r.info)), wellSize: 40 })
          Column({ space: 4 }) {
            Text(this.titleOf(r))
              .fontSize(this.theme.scaled(14))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row({ space: 6 }) {
              ToneLabel({ label: this.statusText(r), tone: this.statusTone(r) })
              Text(r.info.network + ' · ' + r.info.rule + ' · ' + formatBytes(r.info.upload) + ' ↑ ' +
                formatBytes(r.info.download) + ' ↓')
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Glyph({ icon: $r('app.media.ic_chevron_right'), iconSize: 18, tint: this.theme.colors.outline })
        }
        .width('100%')
        .padding({ left: 10, right: 12, top: 10, bottom: 10 })
        .margin({ bottom: 6 })
        .borderRadius(18)
        .backgroundColor(this.theme.colors.surface)
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.tab = 'info';
          this.state.selectConnection(r.info.id);
        })
      }, (r: ConnRecord) => r.info.id + ':' + r.status)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      if (this.rev >= 0) {
        if (this.recOrNull() === null) {
          EmptyHint({ title: Strings.t(K.noData), description: '' })
        } else {
          Row({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              Glyph({ icon: $r('app.media.ic_arrow_back'), iconSize: 22, tint: this.theme.colors.onSurface })
            }
            .width(40)
            .height(40)
            .borderRadius(20)
            .backgroundColor(this.theme.colors.surface)
            .onClick(() => {
              this.state.clearConnectionSelection();
            })

            RecordWell({ label: this.wellLabel(this.recordOrEmpty()), wellSize: 44 })

            Column({ space: 4 }) {
              Text(this.titleOf(this.recordOrEmpty()))
                .fontSize(this.theme.scaled(17))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Row({ space: 6 }) {
                ToneLabel({
                  label: this.statusText(this.recordOrEmpty()),
                  tone: this.statusTone(this.recordOrEmpty())
                })
                ToneLabel({
                  label: lifetimeText(this.durationOf(this.recordOrEmpty())),
                  tone: 'neutral'
                })
                if (this.recordOrEmpty().info.mitm) {
                  ToneLabel({ label: 'MITM', tone: 'neutral' })
                }
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (this.recordOrEmpty().status === 'active') {
              Text(Strings.t(K.closeConnection))
                .fontSize(this.theme.scaled(12))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.error)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .borderRadius(16)
                .backgroundColor(toneBg(this.theme, 'error'))
                .onClick(() => {
                  const id = this.recordOrEmpty().info.id;
                  this.state.closeConnection(id).catch(() => {
                    // error shown by state.lastError
                  });
                })
            }
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 10, bottom: 8 })
          .alignItems(VerticalAlign.Center)

          SegmentedControl({
            options: this.tabOptions(),
            values: this.tabValues(),
            selected: this.tab,
            onSelect: (v: string) => {
              this.onTab(v);
            }
          })
          .margin({ left: 14, right: 14, bottom: 4 })

          Scroll() {
            Column() {
              // ForEach([rev]) re-creates the tab body whenever the run log changes.
              ForEach([this.rev], (rv: number) => {
                if (this.tab === 'info') {
                  this.infoTab(this.recordOrEmpty())
                } else if (this.tab === 'http') {
                  this.httpTab(this.recordOrEmpty())
                } else {
                  this.relatedTab()
                }
              }, (rv: number) => 'conn-detail-' + this.tab + '-' + rv.toString())
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 8, bottom: 24 })
          }
          .layoutWeight(1)
          .scrollBar(BarState.Auto)
          .align(Alignment.TopStart)
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
    .alignItems(HorizontalAlign.Start)
  }

  /** Non-null view for builders (rec() is checked before calling them). */
  private recordOrEmpty(): ConnRecord {
    const r = this.rev >= 0 ? this.rec() : null;
    if (r !== null) {
      return r;
    }
    const info: ConnectionInfo = {
      id: '',
      idNum: 0,
      start: 0,
      network: '',
      sourceIp: '',
      sourcePort: 0,
      destinationPort: 0,
      inboundType: '',
      mitm: false,
      mitmRefused: false,
      chains: [],
      rule: '',
      rulePayload: '',
      upload: 0,
      download: 0
    };
    const empty: ConnRecord = { info: info, status: '', closedAt: 0, endReason: '', endMessage: '' };
    return empty;
  }
}
