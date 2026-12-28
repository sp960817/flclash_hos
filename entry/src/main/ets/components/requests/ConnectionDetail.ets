/**
 * Connection detail (FlClash features/connection/tracker_*.dart, detail_tabs.dart).
 * Shown by RequestsView as a full-screen overlay over the list: back bar,
 * tabs Info | HTTP | Related, metadata / chains / rule / timing / process,
 * mitm.exchanges {connection} for the HTTP tab, and connections of the same
 * run related to this one.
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
import { clockHms, formatDuration, hostPort } from './Format';

class TimingPoint {
  label: string = '';
  offset: number = 0;

  constructor(label: string, offset: number) {
    this.label = label;
    this.offset = offset;
  }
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

  @Builder
  row(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(this.theme.scaled(12))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width(108)
      Text(value === '' ? '-' : value)
        .fontSize(this.theme.scaled(13))
        .fontColor(this.theme.colors.onSurface)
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
  infoTab(rec: ConnRecord) {
    Column() {
      this.sectionTitle(Strings.t(K.connectionInfo))
      this.row(Strings.t(K.host), connHost(rec.info))
      if (rec.info.destinationIp !== undefined) {
        this.row(Strings.t(K.destination), hostPort(rec.info.destinationIp, rec.info.destinationPort))
      }
      if (rec.info.remoteDestination !== undefined) {
        this.row(Strings.t(K.connectionPath), rec.info.remoteDestination)
      }
      this.row(Strings.t(K.network), rec.info.network + ' · ' + rec.info.inboundType)
      if (rec.info.inboundName !== undefined) {
        this.row(Strings.t(K.inbound), rec.info.inboundName)
      }
      if (rec.info.inboundUser !== undefined) {
        this.row(Strings.t(K.connection), rec.info.inboundUser)
      }
      if (rec.info.dnsMode !== undefined) {
        this.row(Strings.t(K.dnsMode), rec.info.dnsMode)
      }
      if (rec.info.process !== undefined) {
        this.row(Strings.t(K.process), rec.info.process + (rec.info.uid !== undefined ? ' · uid ' + rec.info.uid.toString() : ''))
      }
      if (rec.info.processPath !== undefined) {
        this.row(Strings.t(K.connectionPath), rec.info.processPath)
      }
      this.row(Strings.t(K.source), hostPort(rec.info.sourceIp, rec.info.sourcePort) +
        (rec.info.sourceAsn !== undefined ? ' · ' + rec.info.sourceAsn : '') +
        (rec.info.sourceGeoIp !== undefined && rec.info.sourceGeoIp.length > 0 ? ' · ' + rec.info.sourceGeoIp.join(', ') : ''))

      this.sectionTitle(Strings.t(K.rule))
      this.row(Strings.t(K.rule), rec.info.rule)
      if (rec.info.rulePayload !== '') {
        this.row(Strings.t(K.condition), rec.info.rulePayload)
      }
      if (rec.info.ruleIndex !== undefined) {
        this.row(Strings.t(K.connectionRuleIndex), '#' + rec.info.ruleIndex.toString())
        if (this.ruleLookupText(rec.info) !== '') {
          this.row(Strings.t(K.rules), this.ruleLookupText(rec.info))
        }
      }
      this.row(Strings.t(K.connection), rec.info.chains.length > 0 ? rec.info.chains.join(' → ') : '-')
      if (rec.info.providerChains !== undefined && rec.info.providerChains.length > 0) {
        this.row(Strings.t(K.connection), rec.info.providerChains.join(' → '))
      }
      if (rec.info.specialRules !== undefined) {
        this.row(Strings.t(K.connectionInfo), rec.info.specialRules + (rec.info.specialProxy !== undefined ? ' → ' + rec.info.specialProxy : ''))
      }
      if (rec.info.rematchName !== undefined) {
        this.row(Strings.t(K.connection), rec.info.rematchName)
      }

      this.sectionTitle(Strings.t(K.connectionStats))
      this.row(Strings.t(K.upload), formatBytes(rec.info.upload))
      this.row(Strings.t(K.download), formatBytes(rec.info.download))
      this.row(Strings.t(K.start), clockHms(rec.info.start))
      this.row(Strings.t(K.duration), formatDuration(rec.closedAt > 0 ? rec.closedAt - rec.info.start : Date.now() - rec.info.start))
      this.row(Strings.t(K.status), this.statusText(rec) + (this.endText(rec) !== '' ? ' · ' + this.endText(rec) : ''))
      if (rec.info.failure !== undefined) {
        this.row(Strings.t(K.error), rec.info.failure.kind + ': ' + rec.info.failure.message)
      }

      if (rec.info.timing !== undefined) {
        this.sectionTitle(Strings.t(K.time))
        ForEach(timingPoints(rec.info.timing), (p: TimingPoint) => {
          this.row(p.label, '+' + p.offset.toString() + ' ms')
        }, (p: TimingPoint) => p.label)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  httpTab(rec: ConnRecord) {
    Column() {
      if (!rec.info.mitm) {
        Text(Strings.t(K.mitm) + ': ' + Strings.t(K.noData))
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .padding({ top: 12, bottom: 12 })
      } else if (this.state.connExchangesLoading && this.state.connExchanges.length === 0) {
        Text(Strings.t(K.search) + '…')
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .padding({ top: 12, bottom: 12 })
      } else if (this.state.connExchanges.length === 0) {
        Text(Strings.t(K.noData))
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .padding({ top: 12, bottom: 12 })
      } else {
        ForEach(this.state.connExchanges, (ex: MitmExchangeSummary) => {
          Row({ space: 8 }) {
            Text(ex.method)
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onPrimary)
              .backgroundColor(this.theme.colors.primary)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
            Text(ex.status > 0 ? ex.status.toString() : '…')
              .fontSize(12)
              .fontColor(this.theme.colors.onSurface)
              .width(32)
            Column({ space: 2 }) {
              Text(ex.path !== '' ? ex.path : ex.url)
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(formatDuration(ex.duration) + ' · ↑ ' + formatBytes(ex.requestSize) + ' ↓ ' + formatBytes(ex.responseSize) +
                (ex.kind !== '' ? ' · ' + ex.kind : ''))
                .fontSize(11)
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding(10)
          .margin({ bottom: 6 })
          .borderRadius(12)
          .backgroundColor(this.theme.colors.surfaceContainer)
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
        Text(Strings.t(K.noData))
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .padding({ top: 12, bottom: 12 })
      }
      ForEach(this.related(), (r: ConnRecord) => {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(hostPort(connHost(r.info), r.info.destinationPort))
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(r.info.network + ' · ' + r.info.rule + ' · ↑ ' + formatBytes(r.info.upload) + ' ↓ ' + formatBytes(r.info.download))
              .fontSize(11)
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Glyph({ icon: $r('app.media.ic_chevron_right'), iconSize: 18, tint: this.theme.colors.outline })
        }
        .width('100%')
        .padding(10)
        .margin({ bottom: 6 })
        .borderRadius(12)
        .backgroundColor(this.theme.colors.surfaceContainer)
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
          Column() {
            Text(Strings.t(K.noData))
              .fontSize(this.theme.scaled(14))
              .fontColor(this.theme.colors.onSurfaceVariant)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          Row({ space: 6 }) {
            Row() {
              Glyph({ icon: $r('app.media.ic_arrow_back'), iconSize: 22, tint: this.theme.colors.onSurface })
            }
            .width(40)
            .height(40)
            .justifyContent(FlexAlign.Center)
            .borderRadius(20)
            .onClick(() => {
              this.state.clearConnectionSelection();
            })
            Column({ space: 2 }) {
              Text(hostPort(connHost((this.recordOrEmpty()).info), (this.recordOrEmpty()).info.destinationPort))
                .fontSize(this.theme.scaled(16))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.statusText(this.recordOrEmpty()) +
                (connIsFailed(this.recordOrEmpty()) ? ' · ' + Strings.t(K.connectionsFailed) : '') +
                ' · ' + formatDuration(this.recordOrEmpty().closedAt > 0 ?
                  this.recordOrEmpty().closedAt - this.recordOrEmpty().info.start : Date.now() - this.recordOrEmpty().info.start))
                .fontSize(11)
                .fontColor(connIsFailed(this.recordOrEmpty()) ? this.theme.colors.error : this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            if (this.recordOrEmpty().status === 'active') {
              Text(Strings.t(K.closeConnection))
                .fontSize(12)
                .fontColor(this.theme.colors.error)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(14)
                .backgroundColor(this.theme.colors.surfaceContainer)
                .onClick(() => {
                  const id = this.recordOrEmpty().info.id;
                  this.state.closeConnection(id).catch(() => {
                    // error shown by state.lastError
                  });
                })
            }
          }
          .width('100%')
          .padding({ left: 8, right: 14, top: 6, bottom: 6 })
          .alignItems(VerticalAlign.Center)

          SegmentedControl({
            options: this.tabOptions(),
            values: this.tabValues(),
            selected: this.tab,
            onSelect: (v: string) => {
              this.onTab(v);
            }
          })
          .padding({ left: 14, right: 14, top: 2, bottom: 6 })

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
            .padding({ left: 14, right: 14, bottom: 24 })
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
