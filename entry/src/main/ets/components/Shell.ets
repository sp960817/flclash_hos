/**
 * App shell (FlClash v0.9.7 mobile layout):
 *   bottom navigation: Dashboard / Proxies / Profiles / Tools
 *   More sheet (from Tools): Requests / Resources / Logs / Usage
 *   sub-page stack: sub-pages push as full screens with a back bar
 *
 * Navigation style (floating pill / docked bar) and tab animation (slide /
 * fade) follow the ThemeSnapshot. Sub-page bodies come from
 * services/SubPageRegistry.ets (route id -> WrappedBuilder).
 */
import { common } from '@kit.AbilityKit';
import { ThemeManager, ThemeSnapshot, ThemeType } from '../services/ThemeManager';
import { Strings, K } from '../services/Strings';
import { SubPageArg, SubPageEntry, SubPageRegistry } from '../services/SubPageRegistry';
import { registerBuiltInPages } from './SubPageBuilders';
import { registerAppSubPages } from '../pages/SubPages';
import { MoreSheet } from './MoreSheet';
import { ToolsView, ToolsViewParams } from './ToolsView';
import { ToolsNav } from './tools/ToolsNav';
import { DisclaimerPage } from './tools/DisclaimerPage';
import { DisclaimerStore } from '../services/DisclaimerStore';
import { DashboardView } from './DashboardView';
import { ProxiesView } from './ProxiesView';
import { ProfilesView } from './ProfilesView';
import { RouteBack } from './profiles/RouteHost';
import { Glyph } from './common/Glyph';
import { EmptyState } from './common/EmptyState';

/** Lets the @Entry page forward the system back gesture to the active shell. */
export class ShellBack {
  private static handler: (() => boolean) | null = null;

  static set(handler: (() => boolean) | null): void {
    ShellBack.handler = handler;
  }

  static dispatch(): boolean {
    if (ShellBack.handler === null) {
      return false;
    }
    return ShellBack.handler();
  }
}

class TabItem {
  key: string = '';
  label: string = '';
  icon: Resource;

  constructor(key: string, label: string, icon: Resource) {
    this.key = key;
    this.label = label;
    this.icon = icon;
  }
}

@Component
export struct Shell {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State activeTab: string = 'dashboard';
  @State moreVisible: boolean = false;
  @State stack: SubPageArg[] = [];
  /** First-run disclaimer gate (FlClash `_handlerDisclaimer`): true until accepted. */
  @State needsConsent: boolean = false;
  private bootAttempts: number = 0;

  aboutToAppear(): void {
    this.bootTheme();
    registerBuiltInPages();
    registerAppSubPages();
    // WS9 pages push through ToolsNav (About → Check update, …): bind it to the
    // shell stack so pushes from nested pages reach the real sub-page stack.
    ToolsNav.setHandler((route: string) => {
      this.push(route);
    });
    ShellBack.set(() => this.handleBack());
  }

  aboutToDisappear(): void {
    ToolsNav.setHandler(null);
    ShellBack.set(null);
  }

  private bootTheme(): void {
    if (ThemeManager.get().isInitialized()) {
      this.refreshConsent();
      return;
    }
    try {
      const host: common.Context | undefined = this.getUIContext().getHostContext();
      if (host === undefined) {
        throw new Error('no host context');
      }
      ThemeManager.get().init(host.filesDir, host.getApplicationContext());
      this.refreshConsent();
    } catch (err) {
      // UI context not ready yet: retry shortly, keep defaults until then
      this.bootAttempts++;
      if (this.bootAttempts <= 5) {
        setTimeout(() => {
          this.bootTheme();
        }, 50);
      }
    }
  }

  /** Reads the disclaimer consent pref (SettingsStore is loaded by ThemeManager.init). */
  private refreshConsent(): void {
    this.needsConsent = DisclaimerStore.needsConsent();
  }

  /**
   * Declining the first-run gate exits the app, like FlClash's
   * `handleExit()`: the shell is never revealed without consent. If the
   * ability cannot be finished the gate simply stays up.
   */
  private declineConsent(): void {
    try {
      const host: common.Context | undefined = this.getUIContext().getHostContext();
      if (host !== undefined && host !== null) {
        const ability: common.UIAbilityContext = host as common.UIAbilityContext;
        ability.terminateSelf();
      }
    } catch (err) {
      // stay on the gate
    }
  }

  /** System back: closes the More sheet, pops a sub-page, or returns to Dashboard. */
  handleBack(): boolean {
    if (this.needsConsent) {
      return true;
    }
    if (this.moreVisible) {
      this.moreVisible = false;
      return true;
    }
    // An embedded RouteHost (resources → rule_form / filter_form, scripts →
    // editor, Profiles overlay …) closes first; editor pages call
    // ShellBack.dispatch() on save/cancel and expect to land back on their
    // host page, not to pop the whole shell sub-page.
    if (RouteBack.dispatch()) {
      return true;
    }
    if (this.stack.length > 0) {
      this.pop();
      return true;
    }
    if (this.activeTab !== 'dashboard') {
      this.switchTab('dashboard');
      return true;
    }
    return false;
  }

  private tabs(): TabItem[] {
    return [
      new TabItem('dashboard', Strings.t(K.dashboard), $r('app.media.ic_tab_dashboard')),
      new TabItem('proxies', Strings.t(K.proxies), $r('app.media.ic_tab_proxies')),
      new TabItem('profiles', Strings.t(K.profiles), $r('app.media.ic_tab_profiles')),
      new TabItem('tools', Strings.t(K.tools), $r('app.media.ic_tab_tools'))
    ];
  }

  private toolsParams(): ToolsViewParams {
    const p: ToolsViewParams = new ToolsViewParams();
    p.title = Strings.t(K.tools);
    p.moreTitle = Strings.t(K.more);
    p.onOpenMore = () => {
      this.moreVisible = true;
    };
    p.onOpen = (route: string) => {
      this.push(route);
    };
    return p;
  }

  // ---- navigation ---------------------------------------------------------

  private switchTab(key: string): void {
    if (this.activeTab === key) {
      return;
    }
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
      this.activeTab = key;
    });
  }

  private push(route: string, param: string = ''): void {
    if (route === '') {
      return;
    }
    // Unknown ids still open a placeholder page (EmptyState "service coming
    // soon", title = route id) instead of silently doing nothing — same
    // degradation as WS3's RouteHost.missing().
    this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
      this.stack.push(new SubPageArg(route, param));
    });
  }

  private pop(): void {
    if (this.stack.length === 0) {
      return;
    }
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseIn }, () => {
      this.stack = this.stack.slice(0, this.stack.length - 1);
    });
  }

  private hasStack(): boolean {
    return this.stack.length > 0;
  }

  private topArg(): SubPageArg {
    return this.stack[this.stack.length - 1];
  }

  private topEntry(): SubPageEntry | null {
    if (this.stack.length === 0) {
      return null;
    }
    return SubPageRegistry.get().get(this.stack[this.stack.length - 1].route);
  }

  private topTitle(): string {
    const entry: SubPageEntry | null = this.topEntry();
    if (entry === null) {
      return this.stack.length > 0 ? this.topArg().route : '';
    }
    return Strings.t(entry.titleKey);
  }

  private tabEffect(): TransitionEffect {
    if (this.theme.tabAnimation === 'slide') {
      return TransitionEffect.translate({ x: '6%', y: 0 })
        .combine(TransitionEffect.OPACITY)
        .animation({ duration: 180, curve: Curve.EaseOut });
    }
    return TransitionEffect.OPACITY.animation({ duration: 160, curve: Curve.EaseOut });
  }

  // ---- builders -----------------------------------------------------------

  /** Neutral platter behind the selected destination, one level above the dock. */
  private platterColor(): string {
    return this.theme.isDark ? this.theme.colors.surfaceContainerHigh : this.theme.colors.surfaceContainer;
  }

  @Builder
  tabItem(item: TabItem) {
    Column({ space: 2 }) {
      Glyph({
        icon: item.icon,
        iconSize: 22,
        tint: this.activeTab === item.key ? this.theme.colors.primary : this.theme.colors.onSurfaceVariant
      })
      Text(item.label)
        .fontSize(10)
        .fontWeight(this.activeTab === item.key ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.activeTab === item.key ? this.theme.colors.primary : this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .lineHeight(12)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .height(54)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .borderRadius(20)
    .backgroundColor(this.activeTab === item.key ? this.platterColor() : '#00000000')
    .onClick(() => {
      this.switchTab(item.key);
    })
  }

  @Builder
  tabBody() {
    if (this.activeTab === 'dashboard') {
      Stack() {
        DashboardView()
      }
      .width('100%')
      .height('100%')
      .transition(this.tabEffect())
    } else if (this.activeTab === 'proxies') {
      Stack() {
        ProxiesView()
      }
      .width('100%')
      .height('100%')
      .transition(this.tabEffect())
    } else if (this.activeTab === 'profiles') {
      Stack() {
        ProfilesView()
      }
      .width('100%')
      .height('100%')
      .transition(this.tabEffect())
    } else {
      Stack() {
        ToolsView(this.toolsParams())
      }
      .width('100%')
      .height('100%')
      .transition(this.tabEffect())
    }
  }

  @Builder
  navBar() {
    if (this.theme.navFloating()) {
      Column() {
        Row() {
          ForEach(this.tabs(), (item: TabItem) => {
            this.tabItem(item)
          }, (item: TabItem) => item.key)
        }
        .width('100%')
        .height(62)
        .padding({ left: 4, right: 4 })
        .borderRadius(31)
        .backgroundColor(this.theme.floatingColor())
        .shadow({
          radius: 20,
          color: this.theme.isDark ? '#33000000' : '#1F000000',
          offsetY: 6
        })
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 10 })
    } else {
      Row() {
        ForEach(this.tabs(), (item: TabItem) => {
          this.tabItem(item)
        }, (item: TabItem) => item.key)
      }
      .width('100%')
      .height(62)
      .padding({ left: 6, right: 6 })
      .alignItems(VerticalAlign.Center)
      .backgroundColor(this.theme.floatingColor())
    }
  }

  @Builder
  subPageBody(entry: SubPageEntry) {
    if (entry.builder !== null) {
      entry.builder.builder(this.topArg())
    } else {
      EmptyState({
        title: Strings.t(entry.titleKey),
        description: Strings.t(K.serviceComingSoon)
      })
    }
  }

  @Builder
  subPage() {
    Column() {
      Row() {
        Row() {
          Glyph({ icon: $r('app.media.ic_arrow_back'), iconSize: 22, tint: this.theme.colors.onSurface })
        }
        .width(44)
        .height(44)
        .justifyContent(FlexAlign.Center)
        .borderRadius(22)
        .backgroundColor(this.theme.floatingColor())
        .shadow({
          radius: 10,
          color: this.theme.isDark ? '#26000000' : '#14000000',
          offsetY: 2
        })
        .onClick(() => {
          if (!RouteBack.dispatch()) {
            this.pop();
          }
        })

        Text(this.topTitle())
          .fontSize(this.theme.scaled(ThemeType.HEADLINE))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 8, right: 8 })

        Row()
          .width(44)
          .height(44)
      }
      .width('100%')
      .height(54)
      .padding({ left: 8, right: 8 })
      .alignItems(VerticalAlign.Center)

      Stack() {
        if (this.topEntry() !== null) {
          this.subPageBody(this.topEntry() as SubPageEntry)
        } else if (this.stack.length > 0) {
          EmptyState({
            title: this.topArg().route,
            description: Strings.t(K.serviceComingSoon)
          })
        }
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
    .transition(TransitionEffect.move(TransitionEdge.END).animation({ duration: 220, curve: Curve.EaseOut }))
  }

  build() {
    if (this.needsConsent) {
      // First-run disclaimer gate (D-2, FlClash `_handlerDisclaimer`): nothing
      // of the shell is mounted until the current DISCLAIMER_VERSION is
      // accepted. Agree goes through the restatement dialog inside
      // DisclaimerPage; Decline exits the app.
      Stack() {
        DisclaimerPage({
          requireConsent: true,
          onExit: () => {
            this.declineConsent();
          },
          onAccepted: () => {
            DisclaimerStore.accept();
            this.needsConsent = false;
          }
        })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.theme.colors.background)
    } else {
      Stack() {
        Column() {
          Stack() {
            this.tabBody()
          }
          .width('100%')
          .layoutWeight(1)

          this.navBar()
        }
        .width('100%')
        .height('100%')
        .backgroundColor(this.theme.colors.background)

        if (this.hasStack()) {
          this.subPage()
        }

        MoreSheet({
          visible: $moreVisible,
          onSelect: (route: string) => {
            this.push(route);
          }
        })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.theme.colors.background)
    }
  }
}
