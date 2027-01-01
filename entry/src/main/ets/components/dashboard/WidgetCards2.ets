import { MeshState } from '../../services/state/MeshState';
import { ensureMitmState, MitmState } from '../../services/state/MitmState';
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
 *
 * Visual tokens follow views/dashboard/style.dart via ./DashboardStyle.
 */
import { HeaderAction } from '../common/HeaderAction';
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
import {
  DASH_BADGE_RADIUS,
  DASH_CARD_RADIUS,
  DASH_TAB_RADIUS,
  dashBarHeights,
  dashCard,
  dashCardShadow,
  dashSeries2,
  dashStatusFill,
  dashStatusOn,
  dashTone,
  dashTone2
} from './DashboardStyle';

/** Short weekday names, Monday first (same CLDR abbreviations as UsagePage). */
function shortWeekdays(locale: string): string[] {
  if (locale === 'zh') {
    return ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  }
  if (locale === 'ja') {
    return ['月', '火', '水', '木', '金', '土', '日'];
  }
  if (locale === 'ko') {
    return ['월', '화', '수', '목', '금', '토', '일'];
  }
  if (locale === 'ru') {
    return ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'];
  }
  if (locale === 'es') {
    return ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
  }
  if (locale === 'fr') {
    return ['lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'];
  }
  return ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
}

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

  @Builder
  stat(value: string, label: string) {
    Column({ space: 2 }) {
      Text(value)
        .fontSize(this.theme.scaled(22))
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(label)
        .fontSize(this.theme.scaled(11))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .padding({ left: 4, right: 4, top: 10, bottom: 10 })
    .alignItems(HorizontalAlign.Center)
  }

  build() {
    Row({ space: 0 }) {
      this.stat(groupCount(this.statOpen()), Strings.t(K.connections))
      this.stat(groupCount(this.udpFlows()), Strings.t(K.memoryUdpFlows))
      this.stat(groupCount(this.natSlots()), Strings.t(K.memoryNat))
    }
    .width('100%')
    .padding(8)
    .borderRadius(DASH_CARD_RADIUS)
    .backgroundColor(dashCard(this.theme))
    .shadow({
      radius: 8,
      color: dashCardShadow(this.theme),
      offsetY: 2
    })
    .alignItems(VerticalAlign.Top)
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
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Image($r('app.media.ic_tools_access'))
          .width(18)
          .height(18)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
        Text(Strings.t(K.intranetIP))
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row() {
          Image($r('app.media.ic_reset'))
            .width(18)
            .height(18)
            .fillColor(this.theme.colors.primary)
            .objectFit(ImageFit.Contain)
        }
        .width(32)
        .height(32)
        .justifyContent(FlexAlign.Center)
        .borderRadius(16)
        .accessibilityText(Strings.t(K.reset))
        .onClick(() => {
          this.refresh();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.ips().length === 0) {
        Text('—')
          .fontSize(this.theme.scaled(24))
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .margin({ top: 12 })
      } else {
        Column({ space: 0 }) {
          ForEach(this.ips(), (ip: string) => {
            Row({ space: 8 }) {
              Text(ip)
                .fontSize(this.theme.scaled(22))
                .fontWeight(FontWeight.Bold)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Text(Strings.t(K.copy))
                .fontSize(this.theme.scaled(13))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.primary)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                .borderRadius(14)
                .backgroundColor(dashTone(this.theme))
            }
            .width('100%')
            .padding({ top: 6, bottom: 6 })
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.copyAddress(ip);
            })
          }, (ip: string) => ip)
        }
        .width('100%')
        .margin({ top: 10 })
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 18, bottom: 18 })
    .borderRadius(DASH_CARD_RADIUS)
    .backgroundColor(dashCard(this.theme))
    .shadow({
      radius: 8,
      color: dashCardShadow(this.theme),
      offsetY: 2
    })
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

  private processWeight(): number {
    const v: number = this.rss();
    return v > 0 ? Math.round(v) : 0;
  }

  private otherWeight(): number {
    let total = 0;
    for (const row of this.distRows()) {
      if (row.bytes > 0) {
        total += row.bytes;
      }
    }
    const rest: number = total - this.rss();
    return rest > 0 ? Math.round(rest) : 0;
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Image($r('app.media.ic_tools_ntp'))
          .width(18)
          .height(18)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
        Text(Strings.t(K.memoryInfo))
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        HeaderAction({
          symbol: $r('sys.symbol.gearshape'),
          label: Strings.t(K.memoryCardSettings),
          buttonSize: 36,
          onTap: () => {
            this.onOpenMemorySettings();
          }
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.rss() > 0 ? trafficText(this.rss()) : '—')
        .fontSize(this.theme.scaled(26))
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .width('100%')
        .margin({ top: 10 })

      if (this.trend()) {
        Row() {
          ForEach(dashBarHeights(this.points(), 56, 2), (height: number) => {
            Rect()
              .height(height)
              .layoutWeight(1)
              .margin({ left: 0.5, right: 0.5 })
              .fill(this.theme.colors.primary)
              .radius(1)
              .opacity(0.85)
          }, (height: number, i: number) => i.toString() + ':' + height.toString())
        }
        .width('100%')
        .height(56)
        .alignItems(VerticalAlign.Bottom)
        .margin({ top: 10 })
      } else {
        Row() {
          if (this.processWeight() > 0) {
            Row()
              .layoutWeight(this.processWeight())
              .height(12)
              .backgroundColor(this.theme.colors.primary)
          }
          if (this.otherWeight() > 0) {
            Row()
              .layoutWeight(this.otherWeight())
              .height(12)
              .backgroundColor(dashSeries2(this.theme))
          }
        }
        .width('100%')
        .height(12)
        .borderRadius(6)
        .backgroundColor(dashTone2(this.theme))
        .clip(true)
        .margin({ top: 10 })

        Column({ space: 0 }) {
          ForEach(this.distRows(), (row: MemoryRow) => {
            Row() {
              Text(row.label)
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(trafficText(row.bytes))
                .fontSize(this.theme.scaled(12))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
            }
            .width('100%')
            .padding({ top: 4, bottom: 4 })
          }, (row: MemoryRow) => row.label + ':' + row.bytes.toString())
        }
        .width('100%')
        .margin({ top: 8 })
      }

      if (this.rss() <= 0) {
        Text(Strings.t(K.memoryCoreNotRunning))
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .margin({ top: 8 })
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 18, bottom: 18 })
    .borderRadius(DASH_CARD_RADIUS)
    .backgroundColor(dashCard(this.theme))
    .shadow({
      radius: 8,
      color: dashCardShadow(this.theme),
      offsetY: 2
    })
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
    return h < 3 ? 3 : h;
  }

  private labels(): string[] {
    const weeks: string[] = shortWeekdays(Strings.current());
    const todayIdx: number = (new Date().getDay() + 6) % 7;
    const count: number = this.recent().length;
    const out: string[] = [];
    for (let i = 0; i < count; i++) {
      if (i === count - 1) {
        out.push(Strings.t(K.usageTodayNarrow));
      } else {
        const offset: number = count - 1 - i;
        out.push(weeks[(todayIdx - offset + 70) % 7]);
      }
    }
    return out;
  }

  private turnOn(): void {
    UsageState.ensure().setStatsOn(true);
    cardStore(this.rev).notify();
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Image($r('app.media.ic_usage'))
          .width(18)
          .height(18)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
        Text(Strings.t(K.trafficUsage))
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Toggle({ type: ToggleType.Switch, isOn: this.state(this.rev).statsOn })
          .accessibilityText(Strings.t(K.trafficUsage))
          .onChange((on: boolean) => { this.state(this.rev).setStatsOn(on); })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (!this.state(this.rev).statsOn) {
        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text(Strings.t(K.disabled))
              .fontSize(this.theme.scaled(18))
              .fontWeight(FontWeight.Bold)
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
            Text(Strings.t(K.usageNotRecording))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(Strings.t(K.turnOn))
            .fontSize(this.theme.scaled(13))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .borderRadius(18)
            .backgroundColor(dashTone(this.theme))
            .onClick(() => {
              this.turnOn();
            })
        }
        .width('100%')
        .margin({ top: 12 })
        .alignItems(VerticalAlign.Center)
      } else {
        Row({ space: 14 }) {
          Column({ space: 0 }) {
            Text(trafficText(this.today().total()))
              .fontSize(this.theme.scaled(26))
              .fontWeight(FontWeight.Bold)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')

            Row() {
              Text(Strings.t(K.usageToday))
                .fontSize(this.theme.scaled(11))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
            }
            .padding({ left: 8, right: 8, top: 2, bottom: 2 })
            .borderRadius(10)
            .backgroundColor(dashTone(this.theme))
            .margin({ top: 6 })

            Text(Strings.t(K.upload) + ' ' + trafficText(this.today().up))
              .fontSize(this.theme.scaled(10))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 8 })
            Text(Strings.t(K.download) + ' ' + trafficText(this.today().down))
              .fontSize(this.theme.scaled(10))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Column({ space: 0 }) {
            Row() {
              ForEach(this.recent(), (v: UsageSum, i: number) => {
                Column() {
                  Row()
                    .width(10)
                    .height(this.barHeight(v, this.maxOf(this.recent())))
                    .borderRadius(3)
                    .backgroundColor(i === this.recent().length - 1
                      ? this.theme.colors.primary
                      : dashSeries2(this.theme))
                    .opacity(v.total() > 0 ? 1 : 0.45)
                }
                .width(14)
                .height(40)
                .justifyContent(FlexAlign.End)
                .alignItems(HorizontalAlign.Center)
              }, (v: UsageSum, i: number) => 'u7' + i.toString() + ':' + v.total().toString())
            }
            .height(40)
            .alignItems(VerticalAlign.Bottom)

            Row() {
              ForEach(this.labels(), (label: string, i: number) => {
                Text(label)
                  .fontSize(this.theme.scaled(9))
                  .fontWeight(i === this.labels().length - 1 ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(i === this.labels().length - 1
                    ? this.theme.colors.onSurface
                    : this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .width(14)
                  .textAlign(TextAlign.Center)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }, (label: string, i: number) => 'ul' + i.toString() + label)
            }
            .margin({ top: 4 })
          }
          .alignItems(HorizontalAlign.End)
        }
        .width('100%')
        .margin({ top: 12 })
        .alignItems(VerticalAlign.Top)
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 18, bottom: 18 })
    .borderRadius(DASH_CARD_RADIUS)
    .backgroundColor(dashCard(this.theme))
    .shadow({
      radius: 8,
      color: dashCardShadow(this.theme),
      offsetY: 2
    })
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

  private problems(): number {
    let n = 0;
    for (const item of this.items()) {
      if (!serviceStatusIsOk(item.status) && !serviceStatusIsPending(item.status)) {
        n++;
      }
    }
    return n;
  }

  private allOk(): boolean {
    const list: ServiceCheck[] = this.items();
    if (list.length === 0) {
      return false;
    }
    for (const item of list) {
      if (!serviceStatusIsOk(item.status)) {
        return false;
      }
    }
    return true;
  }

  private monogram(item: ServiceCheck): string {
    const label: string = serviceTargetLabel(item.name);
    return label !== '' ? label.substring(0, 1).toUpperCase() : '?';
  }

  private verdictText(): string {
    if (this.problems() > 0) {
      return Strings.t(K.serviceAbnormalCount, [this.problems()]);
    }
    return Strings.t(K.serviceAllAvailable);
  }

  private verdictKind(): string {
    return this.problems() > 0 ? 'warn' : 'ok';
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Image($r('app.media.ic_tools_dns'))
          .width(18)
          .height(18)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
        Text(Strings.t(K.serviceStatus))
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
        if (!this.loading() && this.items().length > 0 && (this.problems() > 0 || this.allOk())) {
          Row() {
            Text(this.verdictText())
              .fontSize(this.theme.scaled(11))
              .fontWeight(FontWeight.Medium)
              .fontColor(dashStatusOn(this.theme, this.verdictKind()))
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .height(24)
          .padding({ left: 10, right: 10 })
          .borderRadius(12)
          .backgroundColor(dashStatusFill(this.theme, this.verdictKind()))
          .alignItems(VerticalAlign.Center)
        }
        Blank()
        if (this.loading()) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color(this.theme.colors.primary)
        } else {
          Row() {
            Image($r('app.media.ic_reset'))
              .width(18)
              .height(18)
              .fillColor(this.theme.colors.primary)
              .objectFit(ImageFit.Contain)
          }
          .width(32)
          .height(32)
          .justifyContent(FlexAlign.Center)
          .borderRadius(16)
          .accessibilityText(Strings.t(K.reset))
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
          .margin({ top: 10 })
      } else if (this.items().length === 0) {
        Text(this.loading() ? Strings.t(K.connecting) : '—')
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .margin({ top: 10 })
      } else {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          ForEach(this.items(), (item: ServiceCheck) => {
            Row({ space: 8 }) {
              Row() {
                Text(this.monogram(item))
                  .fontSize(this.theme.scaled(13))
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
              }
              .width(30)
              .height(30)
              .justifyContent(FlexAlign.Center)
              .borderRadius(DASH_BADGE_RADIUS - 5)
              .backgroundColor(dashCard(this.theme))

              Column({ space: 1 }) {
                Text(serviceTargetLabel(item.name))
                  .fontSize(this.theme.scaled(12))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                Text(this.statusText(item))
                  .fontSize(this.theme.scaled(11))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.statusColor(item.status))
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('48.5%')
            .constraintSize({ minHeight: 48 })
            .padding({ left: 7, right: 12, top: 6, bottom: 6 })
            .borderRadius(DASH_TAB_RADIUS)
            .backgroundColor(dashTone(this.theme))
            .alignItems(VerticalAlign.Center)
            .margin({ bottom: 8 })
          }, (item: ServiceCheck) => item.name + ':' + item.status + ':' + item.delay.toString())
        }
        .width('100%')
        .margin({ top: 12 })
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 18, bottom: 18 })
    .borderRadius(DASH_CARD_RADIUS)
    .backgroundColor(dashCard(this.theme))
    .shadow({
      radius: 8,
      color: dashCardShadow(this.theme),
      offsetY: 2
    })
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
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Image($r('app.media.ic_tools_disclaimer'))
          .width(18)
          .height(18)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
        Text(Strings.t(K.configWarnings))
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row() {
          Text(groupCount(cardStore(this.rev).lastWarnings.length))
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(cardStore(this.rev).lastWarnings.length > 0
              ? dashStatusOn(this.theme, 'warn')
              : this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .height(24)
        .padding({ left: 10, right: 10 })
        .borderRadius(12)
        .backgroundColor(cardStore(this.rev).lastWarnings.length > 0
          ? dashStatusFill(this.theme, 'warn')
          : dashTone(this.theme))
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.warnings().length === 0) {
        Text('—')
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .margin({ top: 10 })
      } else {
        Column({ space: 6 }) {
          ForEach(this.warnings(), (w: WarningInfo) => {
            Row({ space: 8 }) {
              Circle()
                .width(7)
                .height(7)
                .fill(this.levelColor(w.level))
                .margin({ top: 5 })
              Column({ space: 2 }) {
                Text(w.message)
                  .fontSize(this.theme.scaled(13))
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                if (w.path !== '') {
                  Text(w.path)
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
            }
            .width('100%')
            .padding(12)
            .borderRadius(DASH_TAB_RADIUS)
            .backgroundColor(dashTone(this.theme))
            .alignItems(VerticalAlign.Top)
          }, (w: WarningInfo, i: number) => i.toString() + ':' + w.level + ':' + w.path + ':' + w.message)
        }
        .width('100%')
        .margin({ top: 12 })
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 18, bottom: 18 })
    .borderRadius(DASH_CARD_RADIUS)
    .backgroundColor(dashCard(this.theme))
    .shadow({
      radius: 8,
      color: dashCardShadow(this.theme),
      offsetY: 2
    })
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
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Image($r('app.media.ic_tools_tailscale'))
          .width(18)
          .height(18)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
        Text(Strings.t(K.tailscale))
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
          .maxLines(1)
        Toggle({ type: ToggleType.Switch, isOn: this.rev >= 0 && MeshState.ensure().settings.enable })
          .accessibilityText(Strings.t(K.tailscale))
          .onChange((value: boolean) => {
            const mesh = MeshState.ensure();
            const next = mesh.settings.copy();
            next.enable = value;
            mesh.setSettings(next).then((ok: boolean) => {
              if (!ok) {
                this.getUIContext().showAlertDialog({ message: mesh.applyError || Strings.t(K.tailnetFailed) });
              }
            });
          })
        if (this.status() !== null) {
          Row({ space: 6 }) {
            Circle()
              .width(6)
              .height(6)
              .fill((this.status() as MeshStatus).state === 'running'
                ? dashStatusOn(this.theme, 'ok')
                : this.theme.colors.warning)
            Text(this.stateLabel(this.status() as MeshStatus))
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor((this.status() as MeshStatus).state === 'running'
                ? dashStatusOn(this.theme, 'ok')
                : this.theme.colors.warning)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
          }
          .height(24)
          .padding({ left: 10, right: 10 })
          .borderRadius(12)
          .backgroundColor((this.status() as MeshStatus).state === 'running'
            ? dashStatusFill(this.theme, 'ok')
            : dashTone(this.theme))
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.status() === null) {
        Text(this.errorText() !== '' ? Strings.t(K.tailnetFailed) + ' (' + this.errorText() + ')' : Strings.t(K.tailnetOff))
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .margin({ top: 10 })
      } else {
        Text((this.status() as MeshStatus).name !== '' ? (this.status() as MeshStatus).name : Strings.t(K.tailnetThisDevice))
          .fontSize(this.theme.scaled(20))
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 10 })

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
        .margin({ top: 8 })

        if ((this.status() as MeshStatus).state === 'failed' && (this.status() as MeshStatus).error !== undefined
          && (this.status() as MeshStatus).error !== '') {
          Text((this.status() as MeshStatus).error as string)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .margin({ top: 8 })
        }
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 18, bottom: 18 })
    .borderRadius(DASH_CARD_RADIUS)
    .backgroundColor(dashCard(this.theme))
    .shadow({
      radius: 8,
      color: dashCardShadow(this.theme),
      offsetY: 2
    })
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

  private certFileName(): string {
    const cert: MitmCertificateInfo | null = this.cert();
    if (cert === null || cert.subject === '') {
      return 'FlClash CA.crt';
    }
    return cert.subject + '.crt';
  }

  private mitm(_revision: number): MitmState {
    return ensureMitmState();
  }

  private async switchMitm(capture: boolean, value: boolean): Promise<void> {
    const m = this.mitm(this.rev);
    const ok = capture ? await m.setOption('capture', value) : await m.setEnabled(value);
    if (!ok) {
      this.getUIContext().showAlertDialog({ message: m.message || Strings.t(K.mitm) });
    }
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Image($r('app.media.ic_tools_mitm'))
          .width(18)
          .height(18)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
        Text(Strings.t(K.mitm))
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
          .maxLines(1)
        Text(this.modules().length.toString() + ' / ' + Strings.t(K.mitmModules))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: 8 }) {
        Text(Strings.t(K.httpsDecryption)).layoutWeight(1).fontColor(this.theme.colors.onSurface).fontSize(14)
        Button(this.mitm(this.rev).prefs.enable ? 'ON' : 'OFF')
          .enabled(this.mitm(this.rev).busy === '')
          .onClick(() => {
            if (this.mitm(this.rev).prefs.enable) {
              this.switchMitm(false, false);
            } else {
              this.getUIContext().showAlertDialog({
                title: Strings.t(K.httpsDecryption),
                message: Strings.t(K.mitmEnableTip),
                primaryButton: { value: Strings.t(K.cancel), action: () => {} },
                secondaryButton: { value: Strings.t(K.confirm), action: () => { this.switchMitm(false, true); } }
              });
            }
          })
      }.width('100%')
      Row({ space: 8 }) {
        Text(Strings.t(K.httpCapture)).layoutWeight(1).fontColor(this.theme.colors.onSurface).fontSize(14)
        Toggle({ type: ToggleType.Switch, isOn: this.mitm(this.rev).prefs.capture })
          .enabled(this.mitm(this.rev).busy === '')
          .onChange((value: boolean) => { this.switchMitm(true, value); })
      }.width('100%')

      if (this.errorText() === 'unsupported') {
        Text(Strings.t(K.mitmModulesTurnedOff))
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .margin({ top: 10 })
      } else if (this.errorText() !== '') {
        Text(Strings.t(K.serviceFailed) + ' (' + this.errorText() + ')')
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.error)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .margin({ top: 10 })
      } else {
        Column({ space: 6 }) {
          Text(this.cert() !== null ? Strings.t(K.mitmCertificateSavedTip, [this.certFileName()])
            : Strings.t(K.mitmModulesTurnedOff))
            .fontSize(this.theme.scaled(14))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          if (this.cert() !== null) {
            Text(Strings.t(K.mitmCertificateAndroidReadyTip) + ' · ' + this.expiry())
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          Text(Strings.t(K.mitmModules) + ': ' + this.inForceCount().toString() + '/'
            + this.modules().length.toString())
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
        }
        .width('100%')
        .margin({ top: 10 })
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 18, bottom: 18 })
    .borderRadius(DASH_CARD_RADIUS)
    .backgroundColor(dashCard(this.theme))
    .shadow({
      radius: 8,
      color: dashCardShadow(this.theme),
      offsetY: 2
    })
  }
}
