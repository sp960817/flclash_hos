/**
 * Dashboard widget cards, part 1 (WS6) — FlClash v0.9.7 views/dashboard/widgets:
 *   StatusCard      (status_card.dart, classic + bloom styles, exit address, start toggle)
 *   TrafficCard     (traffic.dart / network_speed: speed, 60-sample history, totals, reset)
 *   OutboundModeCard(outbound_mode.dart: rule / global / direct via config.patch)
 *   ProfilesCard    (profiles.dart: current profile + quick switch)
 *   ProxyGroupsCard (proxy_groups.dart: groups + current selection)
 *
 * Cards are pure projections: the parent passes `rev` (bumped on every
 * AppStore / feature notification) so a rebuild reads the latest state.
 *
 * Visual tokens follow views/dashboard/style.dart via ./DashboardStyle:
 * card radius 34, padding 20/18, glyph + title header, tone blocks radius 22,
 * e1 card shadow, onSurface / onSurfaceVariant text roles.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { cardStore, DashboardState } from '../../services/state/DashboardState';
import { ProfilesState } from '../../services/state/ProfilesState';
import { flagEmoji, groupCount, speedText, trafficText } from '../../services/models/DashboardModels';
import { ProfileItem, ProxyGroup, ProxyNode } from '../../services/Models';
import { isEngineRunning } from '../../services/models/CoreModels';
import { VpnManager } from '../../services/VpnManager';
import { GroupIcon } from '../proxies/GroupIcon';
import {
  DASH_BLOCK_RADIUS,
  DASH_CARD_RADIUS,
  DASH_TAB_RADIUS,
  dashAlpha,
  dashBlend,
  dashCard,
  dashCardShadow,
  dashOnColor,
  dashSeries2,
  dashTone,
  dashTone2
} from './DashboardStyle';

@Component
export struct StatusCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;
  @Prop cardStyle: string = 'bloom';
  /** preview mode (status settings sheet): no live data, no actions */
  @Prop preview: boolean = false;
  onOpenStatusSettings: () => void = () => {
  };
  onOpenIpQuality: () => void = () => {
  };
  @State busy: boolean = false;
  @State errorText: string = '';

  private running(): boolean {
    return this.preview || isEngineRunning(cardStore(this.rev).engineStatus);
  }

  // The extension can be active while apply is still downloading the MMDB.
  private canStop(): boolean {
    return this.running() || cardStore(this.rev).vpnActive;
  }

  private toggle(): void {
    if (this.preview || this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    const work: Promise<void> = this.canStop() ? VpnManager.stop() : VpnManager.start();
    work.then(() => {
      this.busy = false;
      cardStore(this.rev).notify();
    }).catch((err: Object) => {
      this.busy = false;
      this.errorText = err instanceof Error ? (err as Error).message : String(err);
      cardStore(this.rev).notify();
    });
  }

  private ipText(): string {
    if (this.preview) {
      return '203.0.113.24';
    }
    const st: DashboardState | null = DashboardState.peek(this.rev);
    if (st === null) {
      return '—';
    }
    if (st.outboundError !== '') {
      return Strings.t(K.serviceFailed);
    }
    if (st.outboundInfo === null) {
      return st.outboundLoading ? '…' : '—';
    }
    if (st.hideIp) {
      return '•••••';
    }
    return st.outboundInfo.ip;
  }

  private country(): string {
    if (this.preview) {
      return 'US';
    }
    const st: DashboardState | null = DashboardState.peek(this.rev);
    if (st === null || st.outboundInfo === null) {
      return '';
    }
    return st.outboundInfo.countryCode;
  }

  private hasExitAddress(): boolean {
    if (this.preview) {
      return true;
    }
    const st: DashboardState | null = DashboardState.peek(this.rev);
    if (st === null) {
      return false;
    }
    return st.statusCardExitAddress && this.running();
  }

  private statusLabel(): string {
    if (this.running()) {
      return Strings.t(K.running);
    }
    return Strings.t(this.canStop() ? K.connecting : K.notRunning);
  }

  private modeLabel(): string {
    const st: DashboardState | null = DashboardState.peek(this.rev);
    const mode: string = st !== null ? st.mode() : 'rule';
    if (mode === 'global') {
      return Strings.t(K.global);
    }
    if (mode === 'direct') {
      return Strings.t(K.direct);
    }
    return Strings.t(K.rule);
  }

  private profileName(): string {
    const id: string = cardStore(this.rev).selectedProfileId;
    for (const p of cardStore(this.rev).profiles) {
      if (p.id === id) {
        return p.name;
      }
    }
    return Strings.t(K.noProfileDirect);
  }

  private flag(): string {
    return flagEmoji(this.country());
  }

  private chipColor(): string {
    if (this.running()) {
      return this.theme.colors.success;
    }
    return this.canStop() ? this.theme.colors.warning : this.theme.colors.onSurfaceVariant;
  }

  private chipBg(): string {
    return this.running() ? this.theme.colors.success : this.theme.colors.surfaceContainerHigh;
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      // style backdrop: classic = cookie tile behind the button, bloom = soft primary halo
      if (this.cardStyle === 'classic') {
        Row()
          .width(96)
          .height(96)
          .borderRadius(30)
          .backgroundColor(this.running()
            ? dashBlend(this.theme.colors.primary, dashCard(this.theme), 0.18)
            : dashTone(this.theme))
          .rotate({ angle: 18 })
          .offset({ x: 34, y: -40 })
      } else {
        Circle()
          .width(104)
          .height(104)
          .fill(this.theme.colors.primary)
          .opacity(0.12)
          .offset({ x: 24, y: -24 })
      }

      Column({ space: 0 }) {
        // header: glyph + title + status chip + settings
        Row({ space: 8 }) {
          Image($r('app.media.ic_tab_dashboard'))
            .width(18)
            .height(18)
            .fillColor(this.theme.colors.onSurfaceVariant)
            .objectFit(ImageFit.Contain)
          Text(Strings.t(K.status))
            .fontSize(this.theme.scaled(15))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
          Row({ space: 6 }) {
            if (this.running() || this.canStop()) {
              Circle()
                .width(6)
                .height(6)
                .fill(this.chipFg())
            }
            Text(this.statusLabel())
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.chipFg())
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
          }
          .height(24)
          .padding({ left: 10, right: 10 })
          .borderRadius(12)
          .backgroundColor(this.chipBg())
          .alignItems(VerticalAlign.Center)
          Blank()
          if (!this.preview) {
            Button({ type: ButtonType.Circle, stateEffect: true }) {
              SymbolGlyph($r('sys.symbol.gearshape'))
                .fontSize(20)
                .fontWeight(FontWeight.Regular)
                .fontColor([this.theme.colors.onSurfaceVariant])
                .renderingStrategy(SymbolRenderingStrategy.SINGLE)
            }
            .width(36)
            .height(36)
            .padding(0)
            .backgroundColor('#00000000')
            .accessibilityText(Strings.t(K.statusCardSettings))
            .onClick(() => {
              this.onOpenStatusSettings();
            })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // body: exit address / runtime info + start button
        Row({ space: 12 }) {
          if (this.hasExitAddress()) {
            Row({ space: 12 }) {
              Stack({ alignContent: Alignment.Center }) {
                Circle()
                  .width(48)
                  .height(48)
                  .fill(dashTone2(this.theme))
                Text(this.flag() !== '' ? this.flag() : '🌐')
                  .fontSize(this.flag() !== '' ? 28 : 22)
                if (!this.preview && DashboardState.peek(this.rev)?.outboundLoading) {
                  LoadingProgress()
                    .width(28)
                    .height(28)
                    .color(this.theme.colors.primary)
                }
              }
              .width(48)
              .height(48)
              .borderRadius(24)
              .shadow({ radius: 6, color: '#26000000', offsetY: 2 })
              .accessibilityText(Strings.t(K.retry))
              .onClick(() => {
                if (!this.preview) {
                  DashboardState.ensure().refreshOutbound(true);
                }
              })

              Column({ space: 4 }) {
                Text(this.ipText())
                  .fontSize(this.theme.scaled(22))
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.outboundFailed() ? this.theme.colors.error
                    : (this.running() ? this.theme.colors.onSurface : this.theme.colors.onSurfaceVariant))
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                  .onClick(() => {
                    if (!this.preview && DashboardState.peek(this.rev)?.outboundInfo !== null) {
                      this.onOpenIpQuality();
                    }
                  })
                Text(this.exitDetail())
                  .fontSize(this.theme.scaled(12))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .layoutWeight(1)
            .alignItems(VerticalAlign.Center)
          } else {
            Column({ space: 8 }) {
              Text(this.profileName())
                .fontSize(this.theme.scaled(22))
                .fontWeight(FontWeight.Bold)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Row({ space: 24 }) {
                Column({ space: 2 }) {
                  Text(Strings.t(K.profile))
                    .fontSize(this.theme.scaled(12))
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                  Text(this.profileName())
                    .fontSize(this.theme.scaled(14))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.theme.colors.onSurface)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .constraintSize({ maxWidth: '55%' })
                Column({ space: 2 }) {
                  Text(Strings.t(K.outboundMode))
                    .fontSize(this.theme.scaled(12))
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                  Text(this.modeLabel())
                    .fontSize(this.theme.scaled(14))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.theme.colors.onSurface)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                }
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }

          // start / stop button
          Stack({ alignContent: Alignment.Center }) {
            if (this.busy) {
              LoadingProgress()
                .width(28)
                .height(28)
                .color(this.theme.colors.onPrimary)
            } else {
              SymbolGlyph(this.canStop() ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill'))
                .fontSize(this.canStop() ? 34 : 38)
                .fontWeight(FontWeight.Medium)
                // A filled accent button reads best with the system-style white
                // glyph; the palette's onPrimary can resolve to black for a
                // bright red seed and makes the control look heavy.
                .fontColor(['#FFFFFFFF'])
                .renderingStrategy(SymbolRenderingStrategy.SINGLE)
                .offset({ x: this.canStop() ? 0 : 2, y: 0 })
            }
          }
          .width(this.cardStyle === 'bloom' ? 100 : 88)
          .height(this.cardStyle === 'bloom' ? 100 : 88)
          .borderRadius(this.cardStyle === 'bloom' ? 34 : 44)
          .backgroundColor(this.theme.colors.primary)
          .shadow({ radius: 14, color: dashAlpha(this.theme.colors.primary, 0.3), offsetY: 6 })
          .onClick(() => {
            this.toggle();
          })
        }
        .width('100%')
        .margin({ top: 12 })
        .alignItems(VerticalAlign.Center)

        if (this.errorText !== '') {
          Text(this.errorText)
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .margin({ top: 8 })
            .width('100%')
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 20, right: 18, top: 18, bottom: 18 })
    .borderRadius(DASH_CARD_RADIUS)
    .backgroundColor(dashCard(this.theme))
    .clip(true)
    .shadow({
      radius: this.theme.isDark ? 16 : 18,
      color: dashCardShadow(this.theme),
      offsetY: this.theme.isDark ? 4 : 6
    })
  }

  private chipFg(): string {
    return this.running() ? dashOnColor(this.chipColor()) : this.chipColor();
  }

  private outboundFailed(): boolean {
    const st: DashboardState | null = DashboardState.peek(this.rev);
    return st !== null && st.outboundError !== '';
  }

  private exitDetail(): string {
    if (this.preview) {
      return Strings.t(K.exitNode) + ' · 42 ms';
    }
    const st: DashboardState | null = DashboardState.peek(this.rev);
    if (st === null) {
      return '';
    }
    if (st.outboundError !== '') {
      return Strings.t(K.tapIconToRetry);
    }
    if (st.outboundInfo === null) {
      return Strings.t(K.connecting);
    }
    const parts: string[] = [];
    if (st.outboundChains.length > 0) {
      parts.push(st.outboundChains[st.outboundChains.length - 1]);
    }
    if (st.outboundDelay > 0) {
      parts.push(st.outboundDelay.toString() + ' ms');
    }
    parts.push(st.outboundInfo.countryCode.toUpperCase());
    return parts.join(' · ');
  }

  private summaryLine(): string {
    if (this.preview) {
      return Strings.t(K.statusExitAddressDesc);
    }
    return this.modeLabel() + ' · ' + this.profileName();
  }
}

@Component
export struct TrafficCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;

  private maxOf(values: number[]): number {
    let max = 1;
    for (const v of values) {
      if (v > max) {
        max = v;
      }
    }
    return max;
  }

  private barHeight(v: number, max: number): number {
    const h: number = v / max * 40;
    return h < 1.5 ? 1.5 : h;
  }

  private speedValue(v: number): string {
    const text: string = speedText(v);
    const idx: number = text.indexOf(' ');
    return idx > 0 ? text.substring(0, idx) : text;
  }

  private speedUnit(v: number): string {
    const text: string = speedText(v);
    const idx: number = text.indexOf(' ');
    return idx > 0 ? text.substring(idx + 1) : '';
  }

  private reset(): void {
    const st: DashboardState | null = DashboardState.peek(this.rev);
    if (st !== null) {
      st.resetTraffic();
    }
  }

  @Builder
  speedTile(up: boolean, speed: number, total: number, history: number[]) {
    Column({ space: 0 }) {
      Row({ space: 4 }) {
        Text(up ? '↑' : '↓')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(up ? this.theme.colors.onSurfaceVariant : this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
        Text(Strings.t(up ? K.upload : K.download))
          .fontSize(this.theme.scaled(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: 4 }) {
        Text(this.speedValue(speed))
          .fontSize(this.theme.scaled(26))
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
        Text(this.speedUnit(speed))
          .fontSize(this.theme.scaled(11))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .margin({ bottom: 4 })
      }
      .width('100%')
      .margin({ top: 2 })
      .alignItems(VerticalAlign.Bottom)

      Text(Strings.t(K.trafficTotal, [trafficText(total)]))
        .fontSize(this.theme.scaled(11))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .margin({ top: 2 })

      Row() {
        ForEach(history, (v: number, i: number) => {
          Column() {
            Blank()
            Rect()
              .width('100%')
              .height(this.barHeight(v, this.maxOf(history)))
              .fill(up ? dashSeries2(this.theme) : this.theme.colors.primary)
              .radius(1)
              .opacity(0.9)
          }
          .height(40)
          .layoutWeight(1)
          .margin({ left: 0.5, right: 0.5 })
        }, (v: number, i: number) => (up ? 'u' : 'd') + i.toString() + ':' + v.toString())
      }
      .width('100%')
      .height(40)
      .alignItems(VerticalAlign.Bottom)
      .margin({ top: 8 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 14, right: 14, top: 12, bottom: 10 })
    .borderRadius(DASH_BLOCK_RADIUS)
    .backgroundColor(dashTone(this.theme))
    .layoutWeight(1)
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Image($r('app.media.ic_requests'))
          .width(18)
          .height(18)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
        Text(Strings.t(K.networkSpeed))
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
          this.reset();
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: 10 }) {
        this.speedTile(true, cardStore(this.rev).traffic.up, cardStore(this.rev).traffic.totalUp,
          cardStore(this.rev).trafficHistoryUp)
        this.speedTile(false, cardStore(this.rev).traffic.down, cardStore(this.rev).traffic.totalDown,
          cardStore(this.rev).trafficHistoryDown)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      .margin({ top: 12 })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 18, bottom: 18 })
    .borderRadius(DASH_CARD_RADIUS)
    .backgroundColor(dashCard(this.theme))
    .shadow({
      radius: this.theme.isDark ? 16 : 18,
      color: dashCardShadow(this.theme),
      offsetY: this.theme.isDark ? 4 : 6
    })
  }
}

@Component
export struct OutboundModeCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;
  @State pending: string = '';
  @State errorText: string = '';

  private modes(): string[] {
    return ['rule', 'global', 'direct'];
  }

  private labels(): string[] {
    return [Strings.t(K.rule), Strings.t(K.global), Strings.t(K.direct)];
  }

  private current(): string {
    const st: DashboardState | null = DashboardState.peek(this.rev);
    const mode: string = st !== null ? st.mode() : 'rule';
    return this.pending !== '' ? this.pending : mode;
  }

  private glyphOf(mode: string): Resource {
    if (mode === 'global') {
      return $r('app.media.ic_language');
    }
    if (mode === 'direct') {
      return $r('app.media.ic_tab_proxies');
    }
    return $r('app.media.ic_logs');
  }

  private pick(mode: string): void {
    if (this.pending !== '' || mode === this.current()) {
      return;
    }
    const st: DashboardState | null = DashboardState.peek(this.rev);
    if (st === null) {
      return;
    }
    this.pending = mode;
    this.errorText = '';
    st.setMode(mode).then(() => {
      this.pending = '';
      cardStore(this.rev).notify();
    }).catch((err: Object) => {
      this.pending = '';
      this.errorText = err instanceof Error ? (err as Error).message : String(err);
      cardStore(this.rev).notify();
    });
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Image($r('app.media.ic_tab_proxies'))
          .width(18)
          .height(18)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
        Text(Strings.t(K.outbound))
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: 3 }) {
        ForEach(this.modes(), (mode: string, index: number) => {
          Column({ space: 2 }) {
            Image(this.glyphOf(mode))
              .width(18)
              .height(18)
              .fillColor(this.current() === mode ? this.theme.colors.onPrimary : this.theme.colors.onSurfaceVariant)
              .objectFit(ImageFit.Contain)
            Text(this.labels()[index])
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.current() === mode ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .textAlign(TextAlign.Center)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .height(48)
          .justifyContent(FlexAlign.Center)
          .layoutWeight(1)
          .borderRadius(22)
          .backgroundColor(this.current() === mode ? this.theme.colors.primary : '#00000000')
          .onClick(() => {
            this.pick(mode);
          })
        }, (mode: string) => mode)
      }
      .width('100%')
      .padding(3)
      .margin({ top: 12 })
      .borderRadius(26)
      .backgroundColor(dashTone(this.theme))
      .alignItems(VerticalAlign.Center)

      if (this.errorText !== '') {
        Text(this.errorText)
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.error)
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
      radius: this.theme.isDark ? 16 : 18,
      color: dashCardShadow(this.theme),
      offsetY: this.theme.isDark ? 4 : 6
    })
  }
}

@Component
export struct ProfilesCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;

  private selectedName(): string {
    for (const p of cardStore(this.rev).profiles) {
      if (p.id === cardStore(this.rev).selectedProfileId) {
        return p.name;
      }
    }
    return '';
  }

  private shownProfiles(): ProfileItem[] {
    return cardStore(this.rev).profiles.slice(0, 4);
  }

  @State applyingId: string = '';
  @State failedName: string = '';
  @State selectionAtFailure: string = '';
  @State sharedFailure: boolean = false;
  @State applyError: string = '';

  private selectionLabel(id: string): string {
    const store: AppStore = cardStore(this.rev);
    if (this.applyingId === id) {
      return Strings.t(K.loading);
    }
    return store.core.isConnected() && isEngineRunning(store.engineStatus) ? Strings.t(K.running) : '✓';
  }

  private recordFailure(item: ProfileItem, reason: string): void {
    const store: AppStore = cardStore(this.rev);
    // An online failure keeps the previous selection. Attribute the error to
    // the attempted profile while that previous selection is still active.
    this.selectionAtFailure = store.selectedProfileId;
    this.failedName = item.name;
    this.applyError = reason;
    this.sharedFailure = reason === store.lastApplyError;
  }

  private failureText(): string {
    const store: AppStore = cardStore(this.rev);
    if (this.applyError === '' || !store.core.isConnected() || this.selectionAtFailure !== store.selectedProfileId
      || (this.sharedFailure && this.applyError !== store.lastApplyError)) {
      return '';
    }
    return this.failedName + ' · ' + this.applyError;
  }

  private async pick(item: ProfileItem): Promise<void> {
    const store: AppStore = cardStore(this.rev);
    if (this.applyingId !== '' || (item.id === store.selectedProfileId
      && this.failureText() === '' && store.lastApplyError === '')) {
      return;
    }
    this.applyingId = item.id;
    this.applyError = '';
    const online: boolean = store.core.isConnected();
    const profiles: ProfilesState = ProfilesState.ensure();
    try {
      const applied: boolean = await profiles.applyProfile(item.id);
      if (!applied && online && store.core.isConnected()) {
        this.recordFailure(item, profiles.lastError());
      }
    } catch (err) {
      this.recordFailure(item, err instanceof Error ? err.message : profiles.lastError());
    } finally {
      this.applyingId = '';
    }
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Image($r('app.media.ic_tab_profiles'))
          .width(18)
          .height(18)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
        Text(Strings.t(K.profile))
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        Text(cardStore(this.rev).profiles.length.toString())
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (cardStore(this.rev).profiles.length === 0) {
        Text(Strings.t(K.noProfileDirect))
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .margin({ top: 12 })
      } else {
        Text(this.selectedName() !== '' ? this.selectedName() : Strings.t(K.noProfileDirect))
          .fontSize(this.theme.scaled(20))
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .margin({ top: 10 })

        Column({ space: 2 }) {
          ForEach(this.shownProfiles(), (item: ProfileItem) => {
            Row({ space: 10 }) {
              Circle()
                .width(7)
                .height(7)
                .fill(item.id === cardStore(this.rev).selectedProfileId
                  ? this.theme.colors.primary
                  : this.theme.colors.outlineVariant)
              Text(item.name)
                .fontSize(this.theme.scaled(14))
                .fontWeight(item.id === cardStore(this.rev).selectedProfileId ? FontWeight.Medium : FontWeight.Normal)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              if (item.id === cardStore(this.rev).selectedProfileId || item.id === this.applyingId) {
                Text(this.selectionLabel(item.id))
                  .fontSize(this.theme.scaled(12))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.primary)
                  .fontFamily(this.theme.fontFamily)
              }
            }
            .width('100%')
            .padding({ left: 2, right: 2, top: 8, bottom: 8 })
            .borderRadius(DASH_TAB_RADIUS)
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.pick(item);
            })
          }, (item: ProfileItem) => JSON.stringify([item.id, item.name]))
        }
        .width('100%')
        .margin({ top: 8 })

        if (this.failureText() !== '') {
          Text(this.failureText())
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .margin({ top: 6 })
        }
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 18, bottom: 18 })
    .borderRadius(DASH_CARD_RADIUS)
    .backgroundColor(dashCard(this.theme))
    .shadow({
      radius: this.theme.isDark ? 16 : 18,
      color: dashCardShadow(this.theme),
      offsetY: this.theme.isDark ? 4 : 6
    })
  }
}

@Component
export struct ProxyGroupsCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;

  private shownGroups(): ProxyGroup[] {
    return cardStore(this.rev).groups.slice(0, 4);
  }

  private groupKey(group: ProxyGroup): string {
    const fields: string[] = [group.name, group.type, group.icon ?? '', group.now ?? ''];
    for (const node of group.nodes) {
      fields.push(node.name);
    }
    return JSON.stringify(fields);
  }

  private nextNode(group: ProxyGroup): string {
    const nodes: ProxyNode[] = group.nodes;
    if (nodes.length === 0) {
      return '';
    }
    const now: string = group.now !== undefined ? group.now : '';
    let at = -1;
    for (let i = 0; i < nodes.length; i++) {
      if (nodes[i].name === now) {
        at = i;
      }
    }
    const next: number = (at + 1) % nodes.length;
    return nodes[next].name;
  }

  private cycle(group: ProxyGroup): void {
    const next: string = this.nextNode(group);
    if (next === '' || next === group.now) {
      return;
    }
    cardStore(this.rev).core.selectProxy(group.name, next).then(() => {
      cardStore(this.rev).notify();
    }).catch(() => {
      // selection refused; the watch will deliver the truth
    });
  }

  private nodeCount(group: ProxyGroup): number {
    const nodes: ProxyNode[] = group.nodes;
    return nodes.length;
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Image($r('app.media.ic_resources'))
          .width(18)
          .height(18)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
        Text(Strings.t(K.proxyGroup))
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        if (cardStore(this.rev).groups.length > 0) {
          Row() {
            Text(groupCount(cardStore(this.rev).groups.length))
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
          }
          .height(24)
          .padding({ left: 10, right: 10 })
          .borderRadius(12)
          .backgroundColor(dashTone(this.theme))
          .alignItems(VerticalAlign.Center)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (cardStore(this.rev).groups.length === 0) {
        Column({ space: 8 }) {
          Stack({ alignContent: Alignment.Center }) {
            Image($r('app.media.ic_resources'))
              .width(26)
              .height(26)
              .fillColor(this.theme.colors.onSurfaceVariant)
              .objectFit(ImageFit.Contain)
          }
          .width(64)
          .height(64)
          .borderRadius(22)
          .backgroundColor(dashTone(this.theme))

          Text(Strings.t(K.proxyGroupEmpty))
            .fontSize(this.theme.scaled(14))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding({ top: 16, bottom: 8 })
        .alignItems(HorizontalAlign.Center)
      } else {
        Column({ space: 2 }) {
          ForEach(this.shownGroups(), (group: ProxyGroup) => {
            Row({ space: 10 }) {
              GroupIcon({
                src: group.icon !== undefined ? group.icon : '',
                groupName: group.name,
                iconStyle: 'filled',
                boxSize: 36
              })
              Column({ space: 2 }) {
                Text(group.name)
                  .fontSize(this.theme.scaled(12))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(group.now !== undefined && group.now !== '' ? group.now : Strings.t(K.direct))
                  .fontSize(this.theme.scaled(14))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Text(group.type + ' · ' + this.nodeCount(group).toString())
                .fontSize(this.theme.scaled(11))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
              Row() {
                Image($r('app.media.ic_reset'))
                  .width(15)
                  .height(15)
                  .fillColor(this.theme.colors.primary)
                  .objectFit(ImageFit.Contain)
              }
              .width(28)
              .height(28)
              .justifyContent(FlexAlign.Center)
              .borderRadius(14)
              .backgroundColor(dashTone(this.theme))
            }
            .width('100%')
            .padding({ left: 2, right: 2, top: 8, bottom: 8 })
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.cycle(group);
            })
          }, (group: ProxyGroup) => this.groupKey(group))
        }
        .width('100%')
        .margin({ top: 8 })
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 18, bottom: 18 })
    .borderRadius(DASH_CARD_RADIUS)
    .backgroundColor(dashCard(this.theme))
    .shadow({
      radius: this.theme.isDark ? 16 : 18,
      color: dashCardShadow(this.theme),
      offsetY: this.theme.isDark ? 4 : 6
    })
  }
}
