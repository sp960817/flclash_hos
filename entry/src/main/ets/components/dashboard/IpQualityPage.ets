/**
 * IP quality page / sheet body (WS6, T8) — port of FlClash v0.9.7
 * features/ip_quality/{ip_quality_sheet.dart, ip_score.dart, labels.dart}.
 *
 * Looks up the outbound address through probe.outboundIp when no address is
 * given (`ipPageParam`), then runs the six-source quality lookup
 * (ProbeApi.lookupIpQuality) and shows:
 *   - score dial (100 cleanest; '—' while no source reports VPN/proxy/Tor)
 *   - score breakdown (type points + per-flag tallies, deductions)
 *   - network rows (address, organization, ASN, reporting sources)
 *   - per-source failures when nothing could be named
 *   - hide-IP switch (persisted in DashboardState)
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { DashboardState } from '../../services/state/DashboardState';
import { probeApi } from '../../services/ProbeApi';
import { SubPageArg } from '../../services/SubPageRegistry';
import {
  IpDeduction,
  IpFlagTally,
  IpQuality,
  IpDeduction as IpDeductionType,
  ipFlagLabelKey,
  ipLevelLabelKey,
  ipQualityDeductions,
  IpQualityFailure,
  ipQualityLevel,
  ipQualityScore,
  ipQualitySourceLabel,
  ipSourceStatusLabelKey,
  ipTallyOf,
  ipTypeLabelKey
} from '../../services/models/DashboardModels';

@Component
export struct IpQualityPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  /** Address to look up; '' = take the dashboard's current outbound IP first. */
  @Prop ip: string = '';
  @State loading: boolean = true;
  @State quality: IpQuality | null = null;
  @State failures: IpQualityFailure[] = [];
  @State failed: boolean = false;
  @State resolvedIp: string = '';
  @State rev: number = 0;
  @State hideIp: boolean = false;
  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    const st: DashboardState = DashboardState.ensure();
    this.hideIp = st.hideIp;
    this.unsub = this.store.subscribe(() => {
      this.rev++;
    });
    this.start();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  async start(): Promise<void> {
    this.loading = true;
    this.failed = false;
    this.quality = null;
    this.failures = [];
    this.rev++;
    let target: string = this.ip.trim();
    if (target === '') {
      const st: DashboardState = DashboardState.ensure();
      if (st.outboundInfo === null) {
        await st.refreshOutbound(true);
      }
      target = st.outboundInfo !== null ? st.outboundInfo.ip : '';
    }
    this.resolvedIp = target;
    if (target === '') {
      this.loading = false;
      this.failed = true;
      this.rev++;
      return;
    }
    try {
      const lookup = await probeApi().lookupIpQuality(target);
      this.quality = lookup.quality;
      this.failures = lookup.failures;
      this.failed = lookup.quality === null;
    } catch (err) {
      this.quality = null;
      this.failures = [];
      this.failed = true;
    }
    this.loading = false;
    this.rev++;
  }

  private score(): number {
    return ipQualityScore(this.quality);
  }

  private level(): string {
    return ipQualityLevel(this.score());
  }

  private levelColor(): string {
    const level: string = this.level();
    if (level === 'good') {
      return this.theme.colors.success;
    }
    if (level === 'normal') {
      return this.theme.colors.warning;
    }
    if (level === 'risky') {
      return this.theme.colors.error;
    }
    return this.theme.colors.outlineVariant;
  }

  private levelText(): string {
    if (this.loading) {
      return Strings.t(K.connecting);
    }
    if (this.failed) {
      return Strings.t(K.ipQualityFailed);
    }
    const level: string = this.level();
    if (level === '') {
      return Strings.t(K.ipScoreUnavailable);
    }
    return Strings.t(ipLevelLabelKey(level));
  }

  private shownIp(): string {
    if (this.resolvedIp === '') {
      return '—';
    }
    return this.hideIp ? '•••••' : this.resolvedIp;
  }

  private deductionTitle(d: IpDeductionType): string {
    if (d.flag === '') {
      return this.quality !== null ? Strings.t(ipTypeLabelKey(this.quality.type)) : '';
    }
    return Strings.t(ipFlagLabelKey(d.flag));
  }

  private deductionSubtitle(d: IpDeductionType): string {
    if (d.flag === '' || this.quality === null) {
      return '';
    }
    const tally: IpFlagTally = ipTallyOf(this.quality, d.flag);
    if (tally.hits > 0 && tally.reporters > 0) {
      return Strings.t(K.ipScoreHits, [tally.hits, tally.reporters]);
    }
    return '';
  }

  private deductionColor(d: IpDeductionType): string {
    if (d.flag === 'tor' || d.flag === 'abuser') {
      return this.theme.colors.error;
    }
    return this.theme.colors.warning;
  }

  private deductions(): IpDeductionType[] {
    return this.quality !== null ? ipQualityDeductions(this.quality) : [];
  }

  private sourceList(): string {
    if (this.quality === null || this.quality.reports.length === 0) {
      return '—';
    }
    const names: string[] = [];
    for (const r of this.quality.reports) {
      names.push(ipQualitySourceLabel(r.source));
    }
    return names.join(' · ');
  }

  private asnText(): string {
    if (this.quality === null || this.quality.asn <= 0) {
      return '—';
    }
    return 'AS' + this.quality.asn.toString();
  }

  private orgText(): string {
    if (this.quality === null || this.quality.organization === '') {
      return '—';
    }
    return this.quality.organization;
  }

  @Builder
  sectionTitle(text: string) {
    Text(text)
      .fontSize(this.theme.scaled(12))
      .fontWeight(FontWeight.Medium)
      .fontColor(this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .width('100%')
      .padding({ top: 12, bottom: 4, left: 4 })
  }

  @Builder
  dataRow(title: string, value: string, color: string) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(this.theme.scaled(14))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
      Text(value)
        .fontSize(this.theme.scaled(13))
        .fontWeight(FontWeight.Medium)
        .fontColor(color !== '' ? color : this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.End)
        .constraintSize({ maxWidth: '62%' })
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Column({ space: 2 }) {
      // ---- score dial ----
      Column({ space: 4 }) {
        Stack() {
          Circle()
            .width(108)
            .height(108)
            .fill('#00000000')
            .stroke(this.levelColor())
            .strokeWidth(9)
          if (this.loading) {
            LoadingProgress()
              .width(34)
              .height(34)
              .color(this.theme.colors.primary)
          } else {
            Column({ space: 0 }) {
              Text(this.score() >= 0 ? this.score().toString() : '—')
                .fontSize(this.theme.scaled(30))
                .fontWeight(FontWeight.Bold)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
              Text(this.failed ? '' : this.levelText())
                .fontSize(this.theme.scaled(11))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.levelColor())
                .fontFamily(this.theme.fontFamily)
            }
            .alignItems(HorizontalAlign.Center)
          }
        }
        .width(108)
        .height(108)

        Text(this.levelText())
          .fontSize(this.theme.scaled(14))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.failed ? this.theme.colors.error : this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)

        Row({ space: 8 }) {
          Text(Strings.t(K.ipQualityRetry))
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(14)
            .backgroundColor(this.theme.colors.surfaceContainer)
            .onClick(() => {
              this.start();
            })
        }
        .margin({ top: 4 })
      }
      .width('100%')
      .padding({ top: 14, bottom: 6 })
      .alignItems(HorizontalAlign.Center)

      // ---- breakdown ----
      if (!this.failed) {
        this.sectionTitle(Strings.t(K.ipScoreBreakdown))
        Column() {
          if (this.loading) {
            this.dataRow(Strings.t(K.ipType), Strings.t(K.connecting), '')
          } else {
            this.dataRow(this.quality !== null ? Strings.t(ipTypeLabelKey(this.quality.type)) : Strings.t(K.ipTypeUnknown),
              this.typePointsText(), this.theme.colors.onSurface)
          }
          if (!this.loading && this.deductions().length === 0) {
            if (this.score() >= 0) {
              this.dataRow(Strings.t(K.ipScoreNoDeductions), '', this.theme.colors.success)
            } else {
              this.dataRow(Strings.t(K.ipScoreUnavailable), '', this.theme.colors.onSurfaceVariant)
            }
          }
          ForEach(this.deductions(), (d: IpDeductionType) => {
            Row({ space: 8 }) {
              Column({ space: 1 }) {
                Text(this.deductionTitle(d))
                  .fontSize(this.theme.scaled(14))
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                if (this.deductionSubtitle(d) !== '') {
                  Text(this.deductionSubtitle(d))
                    .fontSize(this.theme.scaled(11))
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .fontFamily(this.theme.fontFamily)
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Text('−' + d.points.toString())
                .fontSize(this.theme.scaled(13))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.deductionColor(d))
                .fontFamily(this.theme.fontFamily)
            }
            .width('100%')
            .padding({ left: 4, right: 4, top: 8, bottom: 8 })
            .alignItems(VerticalAlign.Center)
          }, (d: IpDeductionType, i: number) => 'ded-' + i.toString() + '-' + d.flag + '-' + d.points.toString())
        }
        .width('100%')
        .padding({ left: 10, right: 10 })
        .borderRadius(18)
        .backgroundColor(this.theme.colors.surfaceContainer)
      }

      // ---- network ----
      if (!this.failed) {
        this.sectionTitle(Strings.t(K.network))
        Column() {
          this.dataRow(Strings.t(K.ipAddress), this.shownIp(), this.theme.colors.onSurface)
          this.dataRow(Strings.t(K.ipOrganization), this.orgText(), '')
          this.dataRow(Strings.t(K.ipAsn), this.asnText(), '')
          this.dataRow(Strings.t(K.ipQualitySources), this.sourceList(), '')
        }
        .width('100%')
        .padding({ left: 10, right: 10 })
        .borderRadius(18)
        .backgroundColor(this.theme.colors.surfaceContainer)
      }

      // ---- source failures ----
      if (this.failed && !this.loading) {
        this.sectionTitle(Strings.t(K.ipQualitySources))
        Column() {
          if (this.failures.length === 0) {
            this.dataRow(Strings.t(K.ipQualityFailed), this.resolvedIp === '' ? Strings.t(K.ipQualityFailed) : '', this.theme.colors.error)
          }
          ForEach(this.failures, (f: IpQualityFailure) => {
            this.dataRow(ipQualitySourceLabel(f.source), Strings.t(ipSourceStatusLabelKey(f.status)), this.theme.colors.onSurfaceVariant)
          }, (f: IpQualityFailure) => 'fail-' + f.source + '-' + f.status)
        }
        .width('100%')
        .padding({ left: 10, right: 10 })
        .borderRadius(18)
        .backgroundColor(this.theme.colors.surfaceContainer)
      }

      // ---- other ----
      this.sectionTitle(Strings.t(K.other))
      Row({ space: 8 }) {
        Text(Strings.t(K.hideIp))
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.hideIp })
          .selectedColor(this.theme.colors.primary)
          .switchPointColor(this.theme.colors.onPrimary)
          .onChange((value: boolean) => {
            if (value !== this.hideIp) {
              this.hideIp = value;
              DashboardState.ensure().setHideIp(value);
            }
          })
      }
      .width('100%')
      .padding({ left: 14, right: 12, top: 8, bottom: 8 })
      .borderRadius(18)
      .backgroundColor(this.theme.colors.surfaceContainer)
      .alignItems(VerticalAlign.Center)

      Text(Strings.t(K.detectionTip))
        .fontSize(this.theme.scaled(11))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 4, right: 4, top: 12, bottom: 4 })
    }
    .width('100%')
  }

  private typePointsText(): string {
    if (this.quality === null) {
      return '—';
    }
    for (const d of this.deductions()) {
      if (d.flag === '') {
        return '−' + d.points.toString();
      }
    }
    return this.score() >= 0 ? Strings.t(K.ipScoreNoDeductions) : '—';
  }
}

/** Route builder for SubPageRegistry id 'ip_quality' (param = IP address, may be ''). */
@Builder
export function ipQualityPageBuilder(arg: SubPageArg) {
  Scroll() {
    Column() {
      IpQualityPage({ ip: arg.param })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 8, bottom: 24 })
  }
  .scrollBar(BarState.Off)
  .width('100%')
  .height('100%')
  .align(Alignment.Top)
}
