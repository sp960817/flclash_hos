/**
 * Dashboard (WS6 rewrite) — FlClash v0.9.7 views/dashboard/dashboard.dart:
 * a configurable list of widget cards (DashboardState.slots) with an edit page
 * (add / remove / reorder), per-slot replacement sheet, status card settings
 * (classic / bloom + exit address), memory card settings (distribution / trend)
 * and the IP-quality sheet opened from the status card's exit address.
 *
 * Widgets live in ./dashboard/WidgetCards.ets + ./dashboard/WidgetCards2.ets and
 * read real core state: engine.state / traffic.watch / proxy.watch / config.general
 * / core.stats / core.lastWarnings / probe.outboundIp / probe.services /
 * mitm.certificate+mitm.moduleStatus / mesh.status + the local usage store.
 */
import { ThemeManager, ThemeSnapshot } from '../services/ThemeManager';
import { Strings, K } from '../services/Strings';
import { AppStore } from '../services/AppStore';
import { DashboardState } from '../services/state/DashboardState';
import { UsageState } from '../services/state/UsageState';
import {
  WIDGET_CONFIG_WARNINGS,
  WIDGET_CONNECTION_STATS,
  WIDGET_CURRENT_OUTBOUND,
  WIDGET_INTRANET_IP,
  WIDGET_MEMORY_INFO,
  WIDGET_MITM_STATUS,
  WIDGET_OUTBOUND_MODE,
  WIDGET_PROFILES,
  WIDGET_PROXY_GROUPS,
  WIDGET_NETWORK_SPEED,
  WIDGET_SERVICE_STATUS,
  WIDGET_TAILNET_STATUS,
  WIDGET_USAGE_TODAY
} from '../services/models/DashboardModels';
import {
  OutboundModeCard,
  ProfilesCard,
  ProxyGroupsCard,
  StatusCard,
  TrafficCard
} from './dashboard/WidgetCards';
import {
  ConfigWarningsCard,
  ConnectionStatsCard,
  IntranetIpCard,
  MemoryCard,
  MitmCard,
  ServiceStatusCard,
  TailnetCard,
  UsageTodayCard
} from './dashboard/WidgetCards2';
import {
  DashboardEditPage,
  MemorySettingsSheet,
  StatusSettingsSheet
} from './dashboard/DashboardEditPage';
import { IpQualityPage } from './dashboard/IpQualityPage';
import { registerWs6Pages } from './dashboard/register';
import { dashPage } from './dashboard/DashboardStyle';
import { BottomSheet } from './common/Sheet';
import { HeaderAction } from './common/HeaderAction';

/**
 * Store notifications (traffic, logs, connections, engine events) arrive in
 * bursts of hundreds per second while the core is starting. Rebuilding the
 * whole dashboard (rev++) on every single one starved the JS thread for
 * timers (the 2 s owner monitor never fired). Bursts are coalesced into at
 * most one rebuild per SYNC_COALESCE_MS; the trailing notification always
 * lands, so the last state is never lost.
 */
const SYNC_COALESCE_MS: number = 150;

@Component
export struct DashboardView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State rev: number = 0;
  @State slots: string[] = [];
  @State cardStyle: string = 'bloom';
  @State editVisible: boolean = false;
  @State statusSheet: boolean = false;
  @State memorySheet: boolean = false;
  @State ipSheet: boolean = false;
  @State ipAddr: string = '';
  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;
  private syncTimer: number = -1;
  private mounted: boolean = false;
  private areaVisible: boolean = false;
  private slotsKey: string = '';

  aboutToAppear(): void {
    registerWs6Pages();
    this.mounted = true;
    UsageState.ensure().collectNow();
    this.sync();
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.areaVisible = false;
    this.updateVisibility();
  }

  // Tabs may retain inactive children. Mounting alone does not mean the
  // dashboard is on screen. The full-page editor also covers it as a sibling.
  private updateVisibility(): void {
    const visible = this.mounted && this.areaVisible && !this.editVisible;
    const state = DashboardState.peek();
    if (state !== null) {
      state.setViewVisible(visible);
    }
    if (visible) {
      if (this.unsub === null) {
        this.unsub = this.store.subscribe(() => {
          this.scheduleSync();
        }, ['traffic', 'connections', 'proxies', 'core', 'route', 'mesh', 'mitm', 'events', 'dashboard', 'usage']);
        state?.ensureTimer();
        this.sync();
      }
      return;
    }
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
    if (this.syncTimer !== -1) {
      clearTimeout(this.syncTimer);
      this.syncTimer = -1;
    }
  }

  /** Coalesce store-notification bursts (leading timer, trailing guarantee). */
  private scheduleSync(): void {
    if (this.syncTimer !== -1) {
      return;
    }
    this.syncTimer = setTimeout(() => {
      this.syncTimer = -1;
      this.sync();
    }, SYNC_COALESCE_MS);
  }

  private sync(): void {
    const st: DashboardState | null = DashboardState.peek();
    if (st === null) {
      return;
    }
    // Only write the @State slots when the layout really changed: assigning a
    // fresh array on every notification rebuilt the whole list needlessly.
    const key: string = st.slots.join('\u0001') + '|' + st.statusCardStyle;
    if (key !== this.slotsKey) {
      this.slotsKey = key;
      this.slots = st.slots.slice();
      this.cardStyle = st.statusCardStyle;
    }
    this.rev++;
  }

  private openIpQuality(): void {
    const st: DashboardState | null = DashboardState.peek();
    this.ipAddr = st !== null && st.outboundInfo !== null ? st.outboundInfo.ip : '';
    this.ipSheet = true;
  }

  /**
   * Footer under the widget list. Reading store.coreState / store.coreDetail
   * directly in build() was not tracked by rev, so the footer rendered once at
   * first build (e.g. "starting core") and never re-evaluated after the store
   * connected. Gate both reads on the subscribed @State rev (same idiom as
   * RequestsView / ConnectionDetail) so the if and the Text re-evaluate on
   * every store notification.
   */
  private footerVisible(): boolean {
    return this.rev >= 0 && this.store.coreState !== 'connected';
  }

  private footerText(): string {
    if (this.rev < 0) {
      return '';
    }
    return this.store.coreDetail !== '' ? this.store.coreDetail : Strings.t(K.coreStatus);
  }

  @Builder
  widgetCard(id: string) {
    if (id === WIDGET_CURRENT_OUTBOUND) {
      StatusCard({
        rev: this.rev,
        cardStyle: this.cardStyle,
        onOpenStatusSettings: () => {
          this.statusSheet = true;
        },
        onOpenIpQuality: () => {
          this.openIpQuality();
        }
      })
    } else if (id === WIDGET_NETWORK_SPEED) {
      TrafficCard({ rev: this.rev })
    } else if (id === WIDGET_OUTBOUND_MODE) {
      OutboundModeCard({ rev: this.rev })
    } else if (id === WIDGET_PROFILES) {
      ProfilesCard({ rev: this.rev })
    } else if (id === WIDGET_PROXY_GROUPS) {
      ProxyGroupsCard({ rev: this.rev })
    } else if (id === WIDGET_CONNECTION_STATS) {
      ConnectionStatsCard({ rev: this.rev })
    } else if (id === WIDGET_INTRANET_IP) {
      IntranetIpCard({ rev: this.rev })
    } else if (id === WIDGET_MEMORY_INFO) {
      MemoryCard({
        rev: this.rev,
        onOpenMemorySettings: () => {
          this.memorySheet = true;
        }
      })
    } else if (id === WIDGET_USAGE_TODAY) {
      UsageTodayCard({ rev: this.rev })
    } else if (id === WIDGET_SERVICE_STATUS) {
      ServiceStatusCard({ rev: this.rev })
    } else if (id === WIDGET_CONFIG_WARNINGS) {
      ConfigWarningsCard({ rev: this.rev })
    } else if (id === WIDGET_TAILNET_STATUS) {
      TailnetCard({ rev: this.rev })
    } else if (id === WIDGET_MITM_STATUS) {
      MitmCard({ rev: this.rev })
    }
  }

  @Builder
  statusSheetContent() {
    StatusSettingsSheet({ rev: this.rev })
  }

  @Builder
  memorySheetContent() {
    MemorySettingsSheet({ rev: this.rev })
  }

  @Builder
  ipSheetContent() {
    IpQualityPage({ ip: this.ipAddr })
  }

  build() {
    Stack() {
      Scroll() {
        Row() {
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Text(Strings.t(K.dashboard))
                .fontSize(this.theme.scaled(30))
                .fontWeight(700)
                .fontColor(this.theme.colors.onBackground)
                .fontFamily(this.theme.fontFamily)
                .letterSpacing(-0.5)
                .layoutWeight(1)
              HeaderAction({
                symbol: $r('sys.symbol.square_and_pencil'),
                label: Strings.t(K.edit),
                tone: 'tonal',
                onTap: () => {
                  this.editVisible = true;
                  this.updateVisibility();
                }
              })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            .padding({ top: 8, bottom: 6, left: 2, right: 2 })

            ForEach(this.slots, (id: string) => {
              Column() {
                this.widgetCard(id)
              }
              .width('100%')
            }, (id: string) => id)

            if (this.footerVisible()) {
              Text(this.footerText())
                .fontSize(this.theme.scaled(11))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 4, bottom: 8 })
            }
          }
          .width('100%')
          .constraintSize({ maxWidth: 560 })
          // The floating Tabs bar overlaps scrolling content by design; keep
          // enough tail padding so the final card can clear the dock.
          .padding({ left: 16, right: 16, top: 6, bottom: this.theme.navFloating() ? 108 : 28 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Top)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      if (this.editVisible) {
        DashboardEditPage({
          onClose: () => {
            this.editVisible = false;
            this.updateVisibility();
          }
        })
      }

      BottomSheet({
        visible: $statusSheet,
        title: Strings.t(K.statusCardSettings),
        maxHeightRatio: 0.9
      }) {
        this.statusSheetContent()
      }

      BottomSheet({
        visible: $memorySheet,
        title: Strings.t(K.memoryCardSettings),
        maxHeightRatio: 0.6
      }) {
        this.memorySheetContent()
      }

      BottomSheet({
        visible: $ipSheet,
        title: Strings.t(K.outboundIp),
        maxHeightRatio: 0.9
      }) {
        this.ipSheetContent()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(dashPage(this.theme))
    .onVisibleAreaChange([0], (visible: boolean, ratio: number) => {
      if (this.mounted) {
        this.areaVisible = visible && ratio > 0;
        this.updateVisibility();
      }
    })
  }
}
