/**
 * Dashboard widget cards, part 2 (WS6):
 *   ConnectionStatsCard  (connection_stats.dart: open / udp flows / nat slots)
 *   IntranetIpCard       (intranet_ip.dart: local interface IPv4, @ohos.net.connection)
 *   MemoryCard           (memory_info.dart: distribution | trend, core.stats)
 *   UsageTodayCard       (usage_today.dart: today's bytes + last 7 days, usage store)
 *   ServiceStatusCard    (service_status.dart: probe.services per target)
 *   ConfigWarningsCard   (config_warnings_status.dart: core.lastWarnings)
 *   TailnetCard          (tailnet_status.dart: mesh.status / mesh.watch, degrade gracefully)
 *   MitmCard             (mitm_consent_status.dart: certificate + module status)
 */
import { copyText } from '../requests/Format';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { cardStore, DashboardState } from '../../services/state/DashboardState';
import { UsageState, UsageSum } from '../../services/state/UsageState';
import {
  groupCount,
  MitmCertificateInfo,
  MitmModuleSummary,
  serviceStatusIsOk,
  serviceStatusIsPending,
  serviceStatusLabelKey,
  ServiceCheck,
  serviceTargetLabel,
  trafficText
} from '../../services/models/DashboardModels';
import { MeshStatus, WarningInfo } from '../../services/Models';
import { asRecord, CoreStats } from '../../services/models/CoreModels';

@Component
export struct ConnectionStatsCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;

  private statOpen(): number {
    const st: DashboardState | null = DashboardState.peek(this.rev);
    if (st === null || st.stats === null || st.stats.connections === undefined) {
      return cardStore(this.rev).connections.length;
    }
    const s: CoreStats = st.stats;
    return s.connections !== undefined ? s.connections.open : 0;
  }

  private udpFlows(): number {
    const st: DashboardState | null = DashboardState.peek(this.rev);
    if (st === null || st.stats === null || st.stats.connections === undefined) {
      return 0;
    }
    return st.stats.connections.udpFlows;
  }

  private natSlots(): number {
    const st: DashboardState | null = DashboardState.peek(this.rev);
    if (st === null || st.stats === null || st.stats.connections === undefined) {
      return 0;
    }
    return st.stats.connections.natSlots;
  }

  build() {
    Column({ space: 10 }) {
      Text(Strings.t(K.connectionStats))
        .fontSize(this.theme.scaled(13))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')

      Row({ space: 12 }) {
        Column({ space: 2 }) {
          Text(groupCount(this.statOpen()))
            .fontSize(this.theme.scaled(22))
            .fontWeight(FontWeight.Bold)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
          Text(Strings.t(K.connections))
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Column({ space: 2 }) {
          Text(groupCount(this.udpFlows()))
            .fontSize(this.theme.scaled(22))
            .fontWeight(FontWeight.Bold)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
          Text(Strings.t(K.memoryUdpFlows))
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Column({ space: 2 }) {
          Text(groupCount(this.natSlots()))
            .fontSize(this.theme.scaled(22))
            .fontWeight(FontWeight.Bold)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
          Text(Strings.t(K.memoryNat))
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      Text(Strings.t(K.connectionStatsDesc))
        .fontSize(this.theme.scaled(11))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .backgroundColor(this.theme.colors.surface)
  }
}

@Component
export struct IntranetIpCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;

  private copyAddress(ip: string): void {
    const ok: boolean = copyText(ip);
    this.getUIContext().getPromptAction().showToast({
      message: Strings.t(ok ? K.copySuccess : K.clipboardWriteFailed)
    });
  }

  private ips(): string[] {
    const st: DashboardState | null = DashboardState.peek(this.rev);
    return st !== null ? st.localIps : [];
  }

  private refresh(): void {
    const st: DashboardState | null = DashboardState.peek(this.rev);
    if (st !== null) {
      st.refreshLocalIp();
    }
  }

  build() {
    Column({ space: 8 }) {
      Row() {
        Text(Strings.t(K.intranetIP))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        Text(Strings.t(K.reset))
          .fontSize(this.theme.scaled(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(10)
          .backgroundColor(this.theme.colors.surfaceContainerHigh)
          .onClick(() => {
            this.refresh();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.ips().length === 0) {
        Text('—')
          .fontSize(this.theme.scaled(18))
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      } else {
        ForEach(this.ips(), (ip: string) => {
          Row({ space: 8 }) {
            Text(ip)
              .fontSize(this.theme.scaled(18))
              .fontWeight(FontWeight.Bold)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .layoutWeight(1)
            Text(Strings.t(K.copy))
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.primary)
              .padding(8)
          }
          .width('100%')
          .onClick(() => {
            this.copyAddress(ip);
          })
        }, (ip: string) => ip)
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .backgroundColor(this.theme.colors.surface)
  }
}

@Component
export struct MemoryCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;
  onOpenMemorySettings: () => void = () => {
  };

  private state(): DashboardState | null {
    return DashboardState.peek(this.rev);
  }

  private trend(): boolean {
    const st: DashboardState | null = this.state();
    return st !== null && st.memoryTrend;
  }

  private rss(): number {
    const st: DashboardState | null = this.state();
    if (st === null || st.stats === null) {
      return 0;
    }
    return st.stats.memoryBytes !== undefined ? st.stats.memoryBytes : st.stats.rss;
  }

  private points(): number[] {
    const st: DashboardState | null = this.state();
    return st !== null ? st.memoryTrendPoints : [];
  }

  private maxPoint(): number {
    let max = 1;
    for (const p of this.points()) {
      if (p > max) {
        max = p;
      }
    }
    return max;
  }

  private barHeight(p: number): number {
    const h: number = p / this.maxPoint() * 56;
    return h < 2 ? 2 : h;
  }

  private distRows(): MemoryRow[] {
    const rows: MemoryRow[] = [];
    const st: DashboardState | null = this.state();
    if (st === null || st.stats === null) {
      return rows;
    }
    const s: CoreStats = st.stats;
    rows.push(new MemoryRow(Strings.t(K.memoryProcess), this.rss()));
    if (s.connections !== undefined) {
      rows.push(new MemoryRow(Strings.t(K.connections), s.connections.recordEstimatedBytes !== undefined
        ? s.connections.recordEstimatedBytes : 0));
    }
    if (s.dns !== undefined) {
      let dnsBytes = 0;
      if (s.dns.cacheStorageEstimatedBytes !== undefined) {
        dnsBytes += s.dns.cacheStorageEstimatedBytes;
      }
      if (s.dns.fakeIpStorageEstimatedBytes !== undefined) {
        dnsBytes += s.dns.fakeIpStorageEstimatedBytes;
      }
      rows.push(new MemoryRow(Strings.t(K.memoryDns), dnsBytes));
    }
    if (s.rules !== undefined) {
      rows.push(new MemoryRow(Strings.t(K.memoryRules), s.rules.mainTableBytes));
    }
    if (s.mitm !== undefined) {
      let mitmBytes = 0;
      if (s.mitm.captureBytes !== undefined) {
        mitmBytes += s.mitm.captureBytes.used;
      }
      if (s.mitm.bodyBytes !== undefined) {
        mitmBytes += s.mitm.bodyBytes.used;
      }
      rows.push(new MemoryRow(Strings.t(K.mitm), mitmBytes));
    }
    if (s.geo !== undefined && s.geo.siteEstimatedBytes !== undefined) {
      rows.push(new MemoryRow(Strings.t(K.memorySiteEstimated), s.geo.siteEstimatedBytes));
    }
    if (s.sharedIdleBytes !== undefined) {
      rows.push(new MemoryRow(Strings.t(K.memoryBuffers), s.sharedIdleBytes));
    }
    return rows;
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(Strings.t(K.memoryInfo))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        Text(trafficText(this.rss()))
          .fontSize(this.theme.scaled(20))
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
        Text('⚙')
          .fontSize(15)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .padding({ left: 6, right: 2, top: 4, bottom: 4 })
          .onClick(() => {
            this.onOpenMemorySettings();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.trend()) {
        Row() {
          ForEach(this.points(), (p: number, i: number) => {
            Column() {
              Blank()
              Rect()
                .width('100%')
                .height(this.barHeight(p))
                .fill(this.theme.colors.primary)
                .radius(1)
                .opacity(0.85)
            }
            .height(56)
            .layoutWeight(1)
            .margin({ left: 0.5, right: 0.5 })
          }, (p: number, i: number) => 'm' + i.toString() + ':' + p.toString())
        }
        .width('100%')
        .height(56)
        .alignItems(VerticalAlign.Bottom)
      } else {
        ForEach(this.distRows(), (row: MemoryRow) => {
          Row() {
            Text(row.label)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .layoutWeight(1)
            Text(trafficText(row.bytes))
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
          }
          .width('100%')
          .padding({ top: 2, bottom: 2 })
        }, (row: MemoryRow) => row.label + ':' + row.bytes.toString())
      }

      if (this.rss() <= 0) {
        Text(Strings.t(K.memoryCoreNotRunning))
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .backgroundColor(this.theme.colors.surface)
  }
}

class MemoryRow {
  label: string = '';
  bytes: number = 0;

  constructor(label: string, bytes: number) {
    this.label = label;
    this.bytes = bytes;
  }
}

@Component
export struct UsageTodayCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;

  private state(_revision: number): UsageState {
    return UsageState.ensure();
  }

  private today(): UsageSum {
    return this.state(this.rev).today();
  }

  private recent(): UsageSum[] {
    return this.state(this.rev).recent(7);
  }

  private maxOf(values: UsageSum[]): number {
    let max = 1;
    for (const v of values) {
      if (v.total() > max) {
        max = v.total();
      }
    }
    return max;
  }

  private barHeight(v: UsageSum, max: number): number {
    const h: number = v.total() / max * 40;
    return h < 2 ? 2 : h;
  }

  build() {
    Column({ space: 10 }) {
      Row() {
        Text(Strings.t(K.trafficUsage))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        Text(Strings.t(K.usageToday))
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
      .width('100%')

      Text(trafficText(this.today().total()))
        .fontSize(this.theme.scaled(22))
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .width('100%')

      Row() {
        Text(Strings.t(K.upload) + ' ' + trafficText(this.today().up))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
        Blank()
        Text(Strings.t(K.download) + ' ' + trafficText(this.today().down))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.success)
          .fontFamily(this.theme.fontFamily)
      }
      .width('100%')

      Row() {
        ForEach(this.recent(), (v: UsageSum, i: number) => {
          Column() {
            Blank()
            Rect()
              .width('100%')
              .height(this.barHeight(v, this.maxOf(this.recent())))
              .fill(i === 6 ? this.theme.colors.primary : this.theme.colors.primaryContainer)
              .radius(2)
          }
          .height(40)
          .layoutWeight(1)
          .margin({ left: 2, right: 2 })
        }, (v: UsageSum, i: number) => 'u7' + i.toString() + ':' + v.total().toString())
      }
      .width('100%')
      .height(40)
      .alignItems(VerticalAlign.Bottom)

      if (!this.state(this.rev).statsOn) {
        Text(Strings.t(K.usageNotRecording))
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.error)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .backgroundColor(this.theme.colors.surface)
  }
}

@Component
export struct ServiceStatusCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;

  private state(): DashboardState | null {
    return DashboardState.peek(this.rev);
  }

  private items(): ServiceCheck[] {
    const st: DashboardState | null = this.state();
    return st !== null ? st.services : [];
  }

  private loading(): boolean {
    const st: DashboardState | null = this.state();
    return st !== null && st.servicesLoading;
  }

  private errorText(): string {
    const st: DashboardState | null = this.state();
    if (st === null) {
      return '';
    }
    return st.servicesError;
  }

  private refresh(): void {
    const st: DashboardState | null = this.state();
    if (st !== null) {
      st.refreshServices();
    }
  }

  private statusColor(status: string): string {
    if (serviceStatusIsOk(status)) {
      return this.theme.colors.success;
    }
    if (serviceStatusIsPending(status)) {
      return this.theme.colors.onSurfaceVariant;
    }
    return this.theme.colors.error;
  }

  private statusText(item: ServiceCheck): string {
    const label: string = Strings.t(serviceStatusLabelKey(item.status));
    if (item.delay > 0 && serviceStatusIsOk(item.status)) {
      return label + ' · ' + item.delay.toString() + ' ms';
    }
    return label;
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(Strings.t(K.serviceStatus))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        if (this.loading()) {
          LoadingProgress().width(16).height(16).color(this.theme.colors.primary)
        } else {
          Text(Strings.t(K.reset))
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(10)
            .backgroundColor(this.theme.colors.surfaceContainerHigh)
            .onClick(() => {
              this.refresh();
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.errorText() !== '') {
        Text(this.errorText())
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.error)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      } else if (this.items().length === 0) {
        Text(this.loading() ? Strings.t(K.connecting) : '—')
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      } else {
        ForEach(this.items(), (item: ServiceCheck) => {
          Row({ space: 8 }) {
            Text(serviceTargetLabel(item.name))
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .layoutWeight(1)
            Text(this.statusText(item))
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.statusColor(item.status))
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
          }
          .width('100%')
          .padding({ top: 3, bottom: 3 })
          .alignItems(VerticalAlign.Center)
        }, (item: ServiceCheck) => item.name + ':' + item.status + ':' + item.delay.toString())
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .backgroundColor(this.theme.colors.surface)
  }
}

@Component
export struct ConfigWarningsCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;

  private warnings(): WarningInfo[] {
    return cardStore(this.rev).lastWarnings.slice(0, 6);
  }

  private levelColor(level: string): string {
    if (level === 'error') {
      return this.theme.colors.error;
    }
    if (level === 'warning' || level === 'warn') {
      return this.theme.colors.warning;
    }
    return this.theme.colors.onSurfaceVariant;
  }

  build() {
    Column({ space: 8 }) {
      Row() {
        Text(Strings.t(K.configWarnings))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        Text(groupCount(cardStore(this.rev).lastWarnings.length))
          .fontSize(this.theme.scaled(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(cardStore(this.rev).lastWarnings.length > 0 ? this.theme.colors.warning : this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
      .width('100%')

      if (this.warnings().length === 0) {
        Text('—')
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      } else {
        ForEach(this.warnings(), (w: WarningInfo) => {
          Column({ space: 2 }) {
            Text(w.message)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            if (w.path !== '') {
              Text(w.path)
                .fontSize(this.theme.scaled(10))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
          }
          .width('100%')
          .padding({ left: 8, top: 6, bottom: 6, right: 6 })
          .borderRadius(10)
          .border({ width: { left: 3 }, color: this.levelColor(w.level) })
          .backgroundColor(this.theme.colors.surfaceContainer)
        }, (w: WarningInfo, i: number) => i.toString() + ':' + w.level + ':' + w.path + ':' + w.message)
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .backgroundColor(this.theme.colors.surface)
  }
}

@Component
export struct TailnetCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;

  private status(): MeshStatus | null {
    if (cardStore(this.rev).meshStatus !== null) {
      return cardStore(this.rev).meshStatus;
    }
    const st: DashboardState | null = DashboardState.peek(this.rev);
    return st !== null ? st.mesh : null;
  }

  private errorText(): string {
    const st: DashboardState | null = DashboardState.peek(this.rev);
    return st !== null ? st.meshError : '';
  }

  private stateLabel(status: MeshStatus): string {
    if (status.state === 'running') {
      return Strings.t(K.running);
    }
    if (status.state === 'starting') {
      return Strings.t(K.tailnetConnectingTitle);
    }
    if (status.state === 'needsLogin') {
      return Strings.t(K.tailnetBrowser);
    }
    if (status.state === 'needsApproval') {
      return Strings.t(K.tailnetApprovalTitle);
    }
    if (status.state === 'failed') {
      return Strings.t(K.tailnetFailedTitle);
    }
    return Strings.t(K.tailnetOff);
  }

  private onlinePeers(status: MeshStatus): number {
    let online = 0;
    for (const peer of status.peers) {
      const rec = asRecord(peer);
      if (rec !== null && rec['online'] === true) {
        online++;
      }
    }
    return online;
  }

  build() {
    Column({ space: 8 }) {
      Row() {
        Text(Strings.t(K.tailscale))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        if (this.status() !== null) {
          Text(this.stateLabel(this.status() as MeshStatus))
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor((this.status() as MeshStatus).state === 'running' ? this.theme.colors.success : this.theme.colors.warning)
            .fontFamily(this.theme.fontFamily)
        }
      }
      .width('100%')

      if (this.status() === null) {
        Text(this.errorText() !== '' ? Strings.t(K.tailnetFailed) + ' (' + this.errorText() + ')' : Strings.t(K.tailnetOff))
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      } else {
        Text((this.status() as MeshStatus).name !== '' ? (this.status() as MeshStatus).name : Strings.t(K.tailnetThisDevice))
          .fontSize(this.theme.scaled(17))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Row() {
          Text(Strings.t(K.meshDevices) + ' ' + this.onlinePeers(this.status() as MeshStatus).toString()
            + '/' + (this.status() as MeshStatus).peers.length.toString())
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
          Blank()
          if ((this.status() as MeshStatus).exitNode !== '') {
            Text(Strings.t(K.exitNode) + ' ' + (this.status() as MeshStatus).exitNode)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: '50%' })
          }
        }
        .width('100%')

        if ((this.status() as MeshStatus).state === 'failed' && (this.status() as MeshStatus).error !== undefined
          && (this.status() as MeshStatus).error !== '') {
          Text((this.status() as MeshStatus).error as string)
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .backgroundColor(this.theme.colors.surface)
  }
}

@Component
export struct MitmCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;

  private state(): DashboardState | null {
    return DashboardState.peek(this.rev);
  }

  private cert(): MitmCertificateInfo | null {
    const st: DashboardState | null = this.state();
    return st !== null ? st.mitmCert : null;
  }

  private modules(): MitmModuleSummary[] {
    const st: DashboardState | null = this.state();
    return st !== null ? st.mitmModules : [];
  }

  private inForceCount(): number {
    let n = 0;
    for (const m of this.modules()) {
      if (m.inForce) {
        n++;
      }
    }
    return n;
  }

  private errorText(): string {
    const st: DashboardState | null = this.state();
    return st !== null ? st.mitmError : '';
  }

  private expiry(): string {
    const cert: MitmCertificateInfo | null = this.cert();
    if (cert === null || cert.notAfter.length < 10) {
      return '';
    }
    return cert.notAfter.substring(0, 10);
  }

  build() {
    Column({ space: 8 }) {
      Row() {
        Text(Strings.t(K.mitm))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        Text(this.modules().length.toString() + ' / ' + Strings.t(K.mitmModules))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
      .width('100%')

      if (this.errorText() === 'unsupported') {
        Text(Strings.t(K.mitmModulesTurnedOff))
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      } else if (this.errorText() !== '') {
        Text(Strings.t(K.serviceFailed) + ' (' + this.errorText() + ')')
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.error)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      } else {
        Text(this.cert() !== null ? Strings.t(K.mitmCertificateSavedTip) : Strings.t(K.mitmModulesTurnedOff))
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.cert() !== null) {
          Text(Strings.t(K.mitmCertificateAndroidReadyTip) + ' · ' + this.expiry())
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        Row() {
          Text(Strings.t(K.mitmModuleSystemTip) + ': ' + this.inForceCount().toString() + '/' + this.modules().length.toString())
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .backgroundColor(this.theme.colors.surface)
  }
}
