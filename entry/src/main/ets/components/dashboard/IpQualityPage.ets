/**
 * IP quality page / sheet body (WS6, T8) — port of FlClash v0.9.7
 * features/ip_quality/{ip_quality_sheet.dart, ip_score.dart, labels.dart}.
 *
 * Looks up the outbound address through probe.outboundIp when no address is
 * given (`ipPageParam`), then runs the six-source quality lookup
 * (ProbeApi.lookupIpQuality) and shows:
 *   - open 240° score dial (0-50 risky / 50-80 normal / 80-100 good bands,
 *     full-colour arc + knob at the score; '—' while no source reports)
 *   - score breakdown (type row + per-flag tallies, deductions / Clear)
 *   - network rows (address, organization, ASN, reporting sources)
 *   - per-source failures when nothing could be named
 *   - hide-IP switch (persisted in DashboardState)
 *
 * Layout follows ip_quality_sheet.dart: dial centred on the page, caption
 * section labels, grouped tone blocks with 15 / 12 row roles.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { DashboardState } from '../../services/state/DashboardState';
import { probeApi } from '../../services/ProbeApi';
import { SubPageArg } from '../../services/SubPageRegistry';
import {
  IP_FLAGS,
  IpDeduction,
  IpFlagTally,
  IpQuality,
  IpQualityFailure,
  ipFlagLabelKey,
  ipLevelLabelKey,
  ipQualityDeductions,
  ipQualityLevel,
  ipQualityScore,
  ipQualitySourceLabel,
  ipSourceStatusLabelKey,
  ipTallyOf,
  ipTypeLabelKey
} from '../../services/models/DashboardModels';
import { dashAlpha, dashTone, dashTone2 } from './DashboardStyle';

// Dial geometry (vp): an open gauge, start 150°, clockwise sweep 240°.
const DIAL_W: number = 232;
const DIAL_H: number = 176;
const DIAL_CX: number = 116;
const DIAL_CY: number = 104;
const DIAL_R: number = 86;
const DIAL_START: number = 150;
const DIAL_SWEEP: number = 240;
const DIAL_BAND_INSET: number = 6;

function polarX(cx: number, cy: number, r: number, deg: number): number {
  return cx + r * Math.cos(deg * Math.PI / 180);
}

function polarY(cx: number, cy: number, r: number, deg: number): number {
  return cy + r * Math.sin(deg * Math.PI / 180);
}

/** SVG arc command from fromDeg to toDeg (clockwise, y down). */
function arcOf(cx: number, cy: number, r: number, fromDeg: number, toDeg: number): string {
  const x1: number = polarX(cx, cy, r, fromDeg);
  const y1: number = polarY(cx, cy, r, fromDeg);
  const x2: number = polarX(cx, cy, r, toDeg);
  const y2: number = polarY(cx, cy, r, toDeg);
  const large: number = Math.abs(toDeg - fromDeg) > 180 ? 1 : 0;
  return 'M' + x1.toFixed(2) + ' ' + y1.toFixed(2) + ' A' + r.toFixed(2) + ' ' + r.toFixed(2)
    + ' 0 ' + large.toString() + ' 1 ' + x2.toFixed(2) + ' ' + y2.toFixed(2);
}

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
    }, ['dashboard', 'core']);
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
    return Strings.t(K.ipScore) + ' · ' + Strings.t(ipLevelLabelKey(level));
  }

  private levelTextColor(): string {
    if (this.failed) {
      return this.theme.colors.error;
    }
    if (this.loading || this.level() === '') {
      return this.theme.colors.onSurfaceVariant;
    }
    return this.levelColor();
  }

  private shownIp(): string {
    if (this.resolvedIp === '') {
      return '—';
    }
    return this.hideIp ? '•••••' : this.resolvedIp;
  }

  private deductions(): IpDeduction[] {
    return this.quality !== null ? ipQualityDeductions(this.quality) : [];
  }

  private deductionPoints(flag: string): number {
    for (const d of this.deductions()) {
      if (d.flag === flag) {
        return d.points;
      }
    }
    return -1;
  }

  private typePointsText(): string {
    if (this.quality === null) {
      return '—';
    }
    const points: number = this.deductionPoints('');
    if (points >= 0) {
      return '−' + points.toString();
    }
    return this.score() >= 0 ? Strings.t(K.ipScoreNoDeductions) : '—';
  }

  private typePointsColor(): string {
    return this.deductionPoints('') >= 0 ? this.theme.colors.onSurface : this.theme.colors.onSurfaceVariant;
  }

  private flagRows(): string[] {
    const out: string[] = [];
    const q: IpQuality | null = this.quality;
    if (q === null) {
      return out;
    }
    for (const flag of IP_FLAGS) {
      const tally: IpFlagTally = ipTallyOf(q, flag);
      if (tally.reporters !== 0) {
        const name: string = flag;
        out.push(name);
      }
    }
    return out;
  }

  private flagTallyOf(flag: string): IpFlagTally | null {
    const q: IpQuality | null = this.quality;
    if (q === null) {
      return null;
    }
    return ipTallyOf(q, flag);
  }

  private flagSubtitle(flag: string): string {
    const tally: IpFlagTally | null = this.flagTallyOf(flag);
    if (tally !== null && tally.hits > 0 && tally.reporters > 0) {
      return Strings.t(K.ipScoreHits, [tally.hits, tally.reporters]);
    }
    return '';
  }

  private flagValue(flag: string): string {
    const tally: IpFlagTally | null = this.flagTallyOf(flag);
    if (tally === null) {
      return '—';
    }
    if (tally.hits <= 0) {
      return Strings.t(K.ipScoreClear);
    }
    const points: number = this.deductionPoints(flag);
    return points < 0 ? '—' : '−' + points.toString();
  }

  private flagValueColor(flag: string): string {
    const points: number = this.deductionPoints(flag);
    if (points < 0) {
      return this.theme.colors.onSurfaceVariant;
    }
    if (flag === 'tor' || flag === 'abuser') {
      return this.theme.colors.error;
    }
    return this.theme.colors.warning;
  }

  private sourceList(): string {
    const q: IpQuality | null = this.quality;
    if (q === null || q.reports.length === 0) {
      return '—';
    }
    const names: string[] = [];
    for (const r of q.reports) {
      names.push(ipQualitySourceLabel(r.source));
    }
    return names.join(' · ');
  }

  private typeLabel(): string {
    const q: IpQuality | null = this.quality;
    if (q === null) {
      return Strings.t(K.ipTypeUnknown);
    }
    return Strings.t(ipTypeLabelKey(q.type));
  }

  private asnText(): string {
    const q: IpQuality | null = this.quality;
    if (q === null || q.asn <= 0) {
      return '—';
    }
    return 'AS' + q.asn.toString();
  }

  private orgText(): string {
    const q: IpQuality | null = this.quality;
    if (q === null || q.organization === '') {
      return '—';
    }
    return q.organization;
  }

  // ---- dial geometry --------------------------------------------------------

  private angleOf(limit: number): number {
    return DIAL_START + DIAL_SWEEP * limit / 100;
  }

  private bandPath(fromLimit: number, toLimit: number): string {
    let start: number = this.angleOf(fromLimit);
    let end: number = this.angleOf(toLimit);
    if (fromLimit > 0) {
      start += DIAL_BAND_INSET;
    }
    if (toLimit < 100) {
      end -= DIAL_BAND_INSET;
    }
    if (end <= start) {
      end = start + 1;
    }
    // Path.commands are in px, the geometry above is in vp.
    const s: number = this.getUIContext().vp2px(1);
    return arcOf(DIAL_CX * s, DIAL_CY * s, DIAL_R * s, start, end);
  }

  private fillPath(score: number): string {
    const s: number = this.getUIContext().vp2px(1);
    return arcOf(DIAL_CX * s, DIAL_CY * s, DIAL_R * s, DIAL_START, this.angleOf(score));
  }

  private tipX(score: number): number {
    return polarX(DIAL_CX, DIAL_CY, DIAL_R, this.angleOf(score));
  }

  private tipY(score: number): number {
    return polarY(DIAL_CX, DIAL_CY, DIAL_R, this.angleOf(score));
  }

  private bandStroke(toLimit: number): string {
    let color: string = this.theme.colors.success;
    if (toLimit <= 50) {
      color = this.theme.colors.error;
    } else if (toLimit <= 80) {
      color = this.theme.colors.warning;
    }
    return this.score() >= 0 ? dashAlpha(color, 0.24) : dashTone2(this.theme);
  }

  private fillColor(): string {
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

  @Builder
  sectionTitle(text: string) {
    Text(text)
      .fontSize(this.theme.scaled(12))
      .fontWeight(FontWeight.Medium)
      .fontColor(this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .width('100%')
      .padding({ left: 8, right: 8, top: 14, bottom: 6 })
  }

  @Builder
  dataRow(title: string, subtitle: string, value: string, color: string) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(this.theme.scaled(15))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (subtitle !== '') {
          Text(subtitle)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(value)
        .fontSize(this.theme.scaled(14))
        .fontWeight(FontWeight.Medium)
        .fontColor(color !== '' ? color : this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.End)
        .constraintSize({ maxWidth: '58%' })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  flagRow(flag: string) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(Strings.t(ipFlagLabelKey(flag)))
          .fontSize(this.theme.scaled(15))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.flagSubtitle(flag) !== '') {
          Text(this.flagSubtitle(flag))
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.flagValue(flag))
        .fontSize(this.theme.scaled(14))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.flagValueColor(flag))
        .fontFamily(this.theme.fontFamily)
        .maxLines(2)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Column({ space: 0 }) {
      // ---- score dial ----
      Stack({ alignContent: Alignment.TopStart }) {
        // bands: 0-50 risky, 50-80 normal, 80-100 good
        Path({ width: DIAL_W, height: DIAL_H, commands: this.bandPath(0, 50) })
          .fill('#00000000')
          .fillOpacity(0)
          .stroke(this.bandStroke(50))
          .strokeWidth(14)
          .strokeLineCap(LineCapStyle.Round)
        Path({ width: DIAL_W, height: DIAL_H, commands: this.bandPath(50, 80) })
          .fill('#00000000')
          .fillOpacity(0)
          .stroke(this.bandStroke(80))
          .strokeWidth(14)
          .strokeLineCap(LineCapStyle.Round)
        Path({ width: DIAL_W, height: DIAL_H, commands: this.bandPath(80, 100) })
          .fill('#00000000')
          .fillOpacity(0)
          .stroke(this.bandStroke(100))
          .strokeWidth(14)
          .strokeLineCap(LineCapStyle.Round)

        if (this.score() > 0) {
          Path({ width: DIAL_W, height: DIAL_H, commands: this.fillPath(this.score()) })
            .fill('#00000000')
            .fillOpacity(0)
            .stroke(this.fillColor())
            .strokeWidth(14)
            .strokeLineCap(LineCapStyle.Round)
        }
        if (this.score() >= 0) {
          Circle()
            .width(22)
            .height(22)
            .fill(this.fillColor())
            .position({ x: this.tipX(this.score()) - 11, y: this.tipY(this.score()) - 11 })
          Circle()
            .width(10)
            .height(10)
            .fill(this.theme.colors.surface)
            .position({ x: this.tipX(this.score()) - 5, y: this.tipY(this.score()) - 5 })
        }

        Column({ space: 2 }) {
          if (this.loading) {
            LoadingProgress()
              .width(32)
              .height(32)
              .color(this.theme.colors.primary)
          } else {
            Text(this.score() >= 0 ? this.score().toString() : '—')
              .fontSize(this.theme.scaled(52))
              .fontWeight(FontWeight.Bold)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
          }
          Text(this.levelText())
            .fontSize(this.theme.scaled(13))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.levelTextColor())
            .fontFamily(this.theme.fontFamily)
            .textAlign(TextAlign.Center)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width(170)
        }
        .alignItems(HorizontalAlign.Center)
        .position({ x: 31, y: 56 })

        Row() {
          if (this.loading) {
            LoadingProgress()
              .width(18)
              .height(18)
              .color(this.theme.colors.primary)
          } else {
            Image($r('app.media.ic_reset'))
              .width(18)
              .height(18)
              .fillColor(this.theme.colors.primary)
              .objectFit(ImageFit.Contain)
          }
        }
        .width(36)
        .height(36)
        .justifyContent(FlexAlign.Center)
        .borderRadius(18)
        .backgroundColor(dashTone(this.theme))
        .position({ x: 194, y: 4 })
        .accessibilityText(Strings.t(K.ipQualityRetry))
        .onClick(() => {
          this.start();
        })
      }
      .width(DIAL_W)
      .height(DIAL_H)
      .margin({ top: 6, bottom: 6 })

      // ---- breakdown ----
      if (!this.failed) {
        this.sectionTitle(Strings.t(K.ipScoreBreakdown))
        Column() {
          if (this.loading) {
            this.dataRow(Strings.t(K.ipType), '', Strings.t(K.connecting), '')
          } else if (this.quality !== null) {
            this.dataRow(this.typeLabel(), Strings.t(K.ipType),
              this.typePointsText(), this.typePointsColor())
            ForEach(this.flagRows(), (flag: string) => {
              this.flagRow(flag)
            }, (flag: string) => 'flag-' + flag)
          } else {
            this.dataRow(Strings.t(K.ipTypeUnknown), Strings.t(K.ipType), '—', '')
          }
        }
        .width('100%')
        .borderRadius(22)
        .backgroundColor(dashTone(this.theme))
      }

      // ---- network ----
      this.sectionTitle(Strings.t(K.network))
      Column() {
        this.dataRow(Strings.t(K.ipAddress), '', this.shownIp(), this.theme.colors.onSurface)
        if (!this.failed) {
          this.dataRow(Strings.t(K.ipOrganization), '', this.orgText(), '')
          this.dataRow(Strings.t(K.ipAsn), '', this.asnText(), '')
          this.dataRow(Strings.t(K.ipQualitySources), '', this.sourceList(), '')
        }
      }
      .width('100%')
      .borderRadius(22)
      .backgroundColor(dashTone(this.theme))

      // ---- source failures ----
      if (this.failed && !this.loading) {
        this.sectionTitle(Strings.t(K.ipQualitySources))
        Column() {
          if (this.failures.length === 0) {
            this.dataRow(Strings.t(K.ipQualityFailed), '', '', this.theme.colors.error)
          }
          ForEach(this.failures, (f: IpQualityFailure) => {
            this.dataRow(ipQualitySourceLabel(f.source), '', Strings.t(ipSourceStatusLabelKey(f.status)),
              this.theme.colors.onSurfaceVariant)
          }, (f: IpQualityFailure) => 'fail-' + f.source + '-' + f.status)
        }
        .width('100%')
        .borderRadius(22)
        .backgroundColor(dashTone(this.theme))
      }

      // ---- other ----
      this.sectionTitle(Strings.t(K.other))
      Row({ space: 8 }) {
        Text(Strings.t(K.hideIp))
          .fontSize(this.theme.scaled(15))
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
      .borderRadius(22)
      .backgroundColor(dashTone(this.theme))
      .alignItems(VerticalAlign.Center)

      Text(Strings.t(K.detectionTip))
        .fontSize(this.theme.scaled(12))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 8, right: 8, top: 12, bottom: 4 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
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
