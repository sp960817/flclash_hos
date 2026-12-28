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
    if (this.preview) {
      return true;
    }
    return cardStore(this.rev).vpnActive || isEngineRunning(cardStore(this.rev).engineStatus);
  }

  private toggle(): void {
    if (this.preview || this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    // Same condition as the icon/label (running()): an engine still reported
    // running by the extension's events must be stoppable, not restartable.
    const stop: boolean = cardStore(this.rev).vpnActive || isEngineRunning(cardStore(this.rev).engineStatus);
    const work: Promise<void> = stop ? VpnManager.stop() : VpnManager.start();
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
    if (this.preview) {
      return Strings.t(K.running);
    }
    return this.running() ? Strings.t(K.running) : Strings.t(K.notRunning);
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
    return this.running() ? this.theme.colors.success : this.theme.colors.onSurfaceVariant;
  }

  private chipBg(): string {
    return this.running() ? '#19107647' : this.theme.colors.surfaceContainerHigh;
  }

  build() {
    Column({ space: 0 }) {
      // header: title + status chip + settings badge
      Row({ space: 8 }) {
        Text(Strings.t(K.status))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.cardStyle === 'bloom' ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        Row({ space: 5 }) {
          Circle()
            .width(7)
            .height(7)
            .fill(this.chipColor())
          Text(this.statusLabel())
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.chipColor())
            .fontFamily(this.theme.fontFamily)
        }
        .padding({ left: 8, right: 9, top: 4, bottom: 4 })
        .borderRadius(12)
        .backgroundColor(this.cardStyle === 'bloom' ? '#33FFFFFF' : this.chipBg())
        if (!this.preview) {
          Text('⚙')
            .fontSize(15)
            .fontColor(this.cardStyle === 'bloom' ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurfaceVariant)
            .padding({ left: 8, right: 4, top: 4, bottom: 4 })
            .onClick(() => {
              this.onOpenStatusSettings();
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      // body: exit address / runtime info + start button
      Row({ space: 12 }) {
        Column({ space: 6 }) {
          if (this.hasExitAddress()) {
            Row({ space: 8 }) {
              if (this.flag() !== '') {
                Text(this.flag()).fontSize(26)
              }
              Text(this.ipText())
                .fontSize(this.theme.scaled(19))
                .fontWeight(FontWeight.Bold)
                .fontColor(this.outboundFailed() ? this.theme.colors.error : this.theme.colors.onPrimaryContainer)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
                .onClick(() => {
                  if (!this.preview && DashboardState.ensure().outboundInfo !== null) {
                    this.onOpenIpQuality();
                  }
                })
              if (!this.preview) {
                if (DashboardState.peek(this.rev)?.outboundLoading) {
                  LoadingProgress().width(24).height(24).color(this.theme.colors.primary)
                } else {
                  Text('↻')
                    .fontSize(22)
                    .fontColor(this.theme.colors.primary)
                    .textAlign(TextAlign.Center)
                    .width(36)
                    .height(36)
                    .accessibilityText(Strings.t(K.retry))
                    .onClick(() => {
                      DashboardState.ensure().refreshOutbound(true);
                    })
                }
              }
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Text(this.exitDetail())
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onPrimaryContainer)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .opacity(0.8)
          } else {
            Text(Strings.t(K.status))
              .fontSize(this.theme.scaled(20))
              .fontWeight(FontWeight.Bold)
              .fontColor(this.theme.colors.onPrimaryContainer)
              .fontFamily(this.theme.fontFamily)
            Text(this.summaryLine())
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onPrimaryContainer)
              .fontFamily(this.theme.fontFamily)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .opacity(0.8)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        // start / stop button
        Stack() {
          if (this.busy) {
            LoadingProgress()
              .width(26)
              .height(26)
              .color(this.cardStyle === 'bloom' ? this.theme.colors.primary : this.theme.colors.onPrimary)
          } else {
            Text(this.running() ? '■' : '▶')
              .fontSize(this.running() ? 24 : 26)
              .fontColor(this.cardStyle === 'bloom' ? this.theme.colors.onPrimary : this.theme.colors.onPrimary)
          }
        }
        .width(this.cardStyle === 'bloom' ? 64 : 56)
        .height(this.cardStyle === 'bloom' ? 64 : 56)
        .borderRadius(this.cardStyle === 'bloom' ? 32 : 28)
        .backgroundColor(this.running() ? this.theme.colors.error : this.theme.colors.primary)
        .shadow({ radius: 12, color: '#33000000', offsetY: 4 })
        .onClick(() => {
          this.toggle();
        })
      }
      .width('100%')
      .margin({ top: 14 })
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
    .padding({ left: 18, right: 16, top: 16, bottom: 18 })
    .borderRadius(28)
    .backgroundColor(this.cardStyle === 'bloom' ? this.theme.colors.primaryContainer : this.theme.colors.surface)
    .border({ width: this.cardStyle === 'bloom' ? 0 : 1, color: this.theme.colors.outlineVariant })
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
    const h: number = v / max * 44;
    return h < 1.5 ? 1.5 : h;
  }

  private reset(): void {
    const st: DashboardState | null = DashboardState.peek(this.rev);
    if (st !== null) {
      st.resetTraffic();
    }
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(Strings.t(K.networkSpeed))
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
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(10)
          .backgroundColor(this.theme.colors.surfaceContainerHigh)
          .onClick(() => {
            this.reset();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row() {
        Column({ space: 2 }) {
          Text(Strings.t(K.upload))
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
          Text(speedText(cardStore(this.rev).traffic.up))
            .fontSize(this.theme.scaled(18))
            .fontWeight(FontWeight.Bold)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        Column({ space: 2 }) {
          Text(Strings.t(K.download))
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
          Text(speedText(cardStore(this.rev).traffic.down))
            .fontSize(this.theme.scaled(18))
            .fontWeight(FontWeight.Bold)
            .fontColor(this.theme.colors.success)
            .fontFamily(this.theme.fontFamily)
        }
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')

      // 60-sample history: download bars (row A) + upload bars (row B), aligned to the same max
      Column({ space: 3 }) {
        Row() {
          ForEach(cardStore(this.rev).trafficHistoryDown, (v: number, i: number) => {
            Column() {
              Blank()
              Rect()
                .width('100%')
                .height(this.barHeight(v, this.maxOf(cardStore(this.rev).trafficHistoryDown)))
                .fill(this.theme.colors.success)
                .radius(1)
                .opacity(0.85)
            }
            .height(44)
            .layoutWeight(1)
            .margin({ left: 0.5, right: 0.5 })
          }, (v: number, i: number) => 'd' + i.toString() + ':' + v.toString())
        }
        .width('100%')
        .height(44)
        .alignItems(VerticalAlign.Bottom)

        Row() {
          ForEach(cardStore(this.rev).trafficHistoryUp, (v: number, i: number) => {
            Column() {
              Blank()
              Rect()
                .width('100%')
                .height(this.barHeight(v, this.maxOf(cardStore(this.rev).trafficHistoryUp)))
                .fill(this.theme.colors.primary)
                .radius(1)
                .opacity(0.85)
            }
            .height(24)
            .layoutWeight(1)
            .margin({ left: 0.5, right: 0.5 })
          }, (v: number, i: number) => 'u' + i.toString() + ':' + v.toString())
        }
        .width('100%')
        .height(24)
        .alignItems(VerticalAlign.Bottom)
      }
      .width('100%')

      Row() {
        Text(Strings.t(K.upload) + ' ' + trafficText(cardStore(this.rev).traffic.totalUp))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
        Blank()
        Text(Strings.t(K.download) + ' ' + trafficText(cardStore(this.rev).traffic.totalDown))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .backgroundColor(this.theme.colors.surface)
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
    Column({ space: 10 }) {
      Text(Strings.t(K.outboundMode))
        .fontSize(this.theme.scaled(13))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')

      Row() {
        ForEach(this.modes(), (mode: string, index: number) => {
          Text(this.labels()[index])
            .fontSize(this.theme.scaled(14))
            .fontWeight(this.current() === mode ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.current() === mode ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .textAlign(TextAlign.Center)
            .maxLines(1)
            .layoutWeight(1)
            .padding({ top: 10, bottom: 10 })
            .borderRadius(16)
            .backgroundColor(this.current() === mode ? this.theme.colors.primary : '#00000000')
            .onClick(() => {
              this.pick(mode);
            })
        }, (mode: string) => mode)
      }
      .width('100%')
      .padding(4)
      .borderRadius(20)
      .backgroundColor(this.theme.colors.surfaceContainer)

      if (this.errorText !== '') {
        Text(this.errorText)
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
    Column({ space: 10 }) {
      Row() {
        Text(Strings.t(K.profile))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        Text(cardStore(this.rev).profiles.length.toString())
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
      .width('100%')

      if (cardStore(this.rev).profiles.length === 0) {
        Text(Strings.t(K.noProfileDirect))
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      } else {
        Text(this.selectedName() !== '' ? this.selectedName() : Strings.t(K.noProfileDirect))
          .fontSize(this.theme.scaled(17))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        ForEach(this.shownProfiles(), (item: ProfileItem) => {
          Row({ space: 8 }) {
            Circle()
              .width(7)
              .height(7)
              .fill(item.id === cardStore(this.rev).selectedProfileId ? this.theme.colors.primary : this.theme.colors.outlineVariant)
            Text(item.name)
              .fontSize(this.theme.scaled(13))
              .fontWeight(item.id === cardStore(this.rev).selectedProfileId ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (item.id === cardStore(this.rev).selectedProfileId || item.id === this.applyingId) {
              Text(this.selectionLabel(item.id))
                .fontSize(this.theme.scaled(11))
                .fontColor(this.theme.colors.primary)
                .fontFamily(this.theme.fontFamily)
            }
          }
          .width('100%')
          .padding({ top: 6, bottom: 6 })
          .onClick(() => {
            this.pick(item);
          })
        }, (item: ProfileItem) => JSON.stringify([item.id, item.name]))
        if (this.failureText() !== '') {
          Text(this.failureText())
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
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
    Column({ space: 10 }) {
      Row() {
        Text(Strings.t(K.proxyGroup))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        Text(groupCount(cardStore(this.rev).groups.length))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
      .width('100%')

      if (cardStore(this.rev).groups.length === 0) {
        Text(Strings.t(K.proxyGroupEmpty))
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      } else {
        ForEach(this.shownGroups(), (group: ProxyGroup) => {
          Row({ space: 8 }) {
            GroupIcon({
              src: group.icon !== undefined ? group.icon : '',
              groupName: group.name,
              iconStyle: 'filled',
              boxSize: 28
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
            Text('⇄')
              .fontSize(16)
              .fontColor(this.theme.colors.primary)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(8)
              .backgroundColor(this.theme.colors.surfaceContainerHigh)
          }
          .width('100%')
          .padding({ top: 6, bottom: 6 })
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.cycle(group);
          })
        }, (group: ProxyGroup) => this.groupKey(group))
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(24)
    .backgroundColor(this.theme.colors.surface)
  }
}
