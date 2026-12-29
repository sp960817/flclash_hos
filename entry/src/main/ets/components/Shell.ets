/**
 * HarmonyOS app shell for the FlClash v0.9.7 information architecture:
 *   four primary destinations: Dashboard / Proxies / Profiles / Tools
 *   More sheet (from Tools): Requests / Resources / Logs / Usage
 *   pushed sub-pages managed by Navigation / NavDestination
 *
 * UI plumbing uses official ArkUI components: Tabs (with the API 26 floating
 * bar mode), SymbolGlyph, Navigation and NavDestination. The palette, text
 * scale and navigation-style preferences still come from ThemeSnapshot.
 */
import { common } from '@kit.AbilityKit';
import { uiMaterial, window } from '@kit.ArkUI';
import { ThemeManager, ThemeSnapshot } from '../services/ThemeManager';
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
import { EmptyState } from './common/EmptyState';
import { applyWindowChrome, enableImmersiveWindow } from '../services/WindowChrome';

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
  symbol: Resource;

  constructor(key: string, label: string, symbol: Resource) {
    this.key = key;
    this.label = label;
    this.symbol = symbol;
  }
}

@Component
export struct Shell {
  @StorageProp('theme') @Watch('onThemeChanged') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State activeTabIndex: number = 0;
  @State moreVisible: boolean = false;
  /** Live system insets (vp): top offsets page content, bottom offsets only
   * the floating dock while scroll content continues behind the indicator. */
  @State topInsetVp: number = 0;
  @State bottomInsetVp: number = 0;
  /** First-run disclaimer gate (FlClash `_handlerDisclaimer`): true until accepted. */
  @State needsConsent: boolean = false;
  private tabsController: TabsController = new TabsController();
  private navStack: NavPathStack = new NavPathStack();
  private windowGeneration: number = 0;
  private chromeDark: boolean = false;
  private bootTimer: number = -1;
  private bootAttempts: number = 0;
  private mainWindow: window.Window | null = null;
  private avoidCallback: ((options: window.AvoidAreaOptions) => void) | null = null;

  aboutToAppear(): void {
    this.windowGeneration++;
    this.bootAttempts = 0;
    this.bootTheme();
    registerBuiltInPages();
    registerAppSubPages();
    // WS9 pages push through ToolsNav (About → Check update, …): bind it to the
    // shell's Navigation stack so nested pushes reach the real sub-page stack.
    ToolsNav.setHandler((route: string) => {
      this.push(route);
    });
    ShellBack.set(() => this.handleBack());
  }

  aboutToDisappear(): void {
    this.windowGeneration++;
    clearTimeout(this.bootTimer);
    ToolsNav.setHandler(null);
    ShellBack.set(null);
    if (this.mainWindow !== null && this.avoidCallback !== null) {
      try {
        this.mainWindow.off('avoidAreaChange', this.avoidCallback);
      } catch (err) {
        // window already gone
      }
    }
    this.avoidCallback = null;
    this.mainWindow = null;
  }

  onThemeChanged(): void {
    if (this.mainWindow !== null && this.chromeDark !== this.theme.isDark) {
      this.chromeDark = this.theme.isDark;
      applyWindowChrome(this.mainWindow, this.chromeDark);
    }
  }

  private syncWindowChrome(): void {
    const host: common.Context | undefined = this.getUIContext().getHostContext();
    if (host === undefined) {
      return;
    }
    const generation: number = this.windowGeneration;
    window.getLastWindow(host).then((win: window.Window) => {
      if (generation !== this.windowGeneration) {
        return;
      }
      enableImmersiveWindow(win).then(() => {
        if (generation !== this.windowGeneration) {
          return;
        }
        this.mainWindow = win;
        this.chromeDark = this.theme.isDark;
        applyWindowChrome(win, this.chromeDark);
        this.updateWindowInsets(win);
        this.watchAvoidArea(win);
      });
    }).catch(() => {
      // The ability applies the initial chrome; preview windows may not have one.
    });
  }

  private updateWindowInsets(win: window.Window): void {
    try {
      const system: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      let bottomPx: number = system.bottomRect.height;
      try {
        const indicator: window.AvoidArea =
          win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
        if (indicator.bottomRect.height > bottomPx) {
          bottomPx = indicator.bottomRect.height;
        }
      } catch (err) {
        // navigation-indicator query is unavailable on some form factors
      }
      const topVp: number = this.getUIContext().px2vp(system.topRect.height);
      const bottomVp: number = this.getUIContext().px2vp(bottomPx);
      if (Math.abs(this.topInsetVp - topVp) > 0.5) {
        this.topInsetVp = topVp;
      }
      if (Math.abs(this.bottomInsetVp - bottomVp) > 0.5) {
        this.bottomInsetVp = bottomVp;
      }
    } catch (err) {
      // keep previous insets
    }
  }

  private watchAvoidArea(win: window.Window): void {
    if (this.avoidCallback !== null) {
      return;
    }
    this.avoidCallback = (options: window.AvoidAreaOptions) => {
      if (options.type !== window.AvoidAreaType.TYPE_SYSTEM &&
        options.type !== window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
        return;
      }
      this.updateWindowInsets(win);
    };
    try {
      win.on('avoidAreaChange', this.avoidCallback);
    } catch (err) {
      this.avoidCallback = null;
    }
  }

  private bootTheme(): void {
    if (ThemeManager.get().isInitialized()) {
      this.refreshConsent();
      this.syncWindowChrome();
      return;
    }
    try {
      const host: common.Context | undefined = this.getUIContext().getHostContext();
      if (host === undefined) {
        throw new Error('no host context');
      }
      ThemeManager.get().init(host.filesDir, host.getApplicationContext());
      this.refreshConsent();
      this.syncWindowChrome();
    } catch (err) {
      // UI context not ready yet: retry shortly, keep defaults until then.
      this.bootAttempts++;
      if (this.bootAttempts <= 5) {
        this.bootTimer = setTimeout(() => {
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
   * Declining the first-run gate exits the app, like FlClash's `handleExit()`:
   * the shell is never revealed without consent.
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

  /**
   * System back: closes the More sheet, pops a Navigation destination or
   * returns to Dashboard. Navigation handles its own top destination first;
   * Index.onBackPress reaches this for the root / overlay state.
   */
  handleBack(): boolean {
    if (this.needsConsent) {
      return true;
    }
    if (this.moreVisible) {
      this.moreVisible = false;
      return true;
    }
    if (RouteBack.dispatch()) {
      return true;
    }
    if (this.navStack.size() > 0) {
      this.navStack.pop(true);
      return true;
    }
    if (this.activeTabIndex !== 0) {
      this.switchTab('dashboard');
      return true;
    }
    return false;
  }

  // Keep tab identities stable when a language change updates their labels.
  private localized(key: string, _revision: number): string {
    return Strings.t(key);
  }

  private tabs(): TabItem[] {
    return [
      new TabItem('dashboard', K.dashboard, $r('sys.symbol.house')),
      new TabItem('proxies', K.proxies, $r('sys.symbol.square_grid_2x2')),
      new TabItem('profiles', K.profiles, $r('sys.symbol.doc_text')),
      new TabItem('tools', K.tools, $r('sys.symbol.gearshape'))
    ];
  }

  private toolsParams(): ToolsViewParams {
    const p: ToolsViewParams = new ToolsViewParams();
    p.localizedTitles = true;
    p.onOpenMore = () => {
      this.moreVisible = true;
    };
    p.onOpen = (route: string) => {
      this.push(route);
    };
    return p;
  }

  private tabOrdinal(key: string): number {
    if (key === 'proxies') {
      return 1;
    }
    if (key === 'profiles') {
      return 2;
    }
    if (key === 'tools') {
      return 3;
    }
    return 0;
  }

  private switchTab(key: string): void {
    const index: number = this.tabOrdinal(key);
    if (index === this.activeTabIndex) {
      return;
    }
    this.activeTabIndex = index;
    this.tabsController.changeIndex(index);
  }

  private push(route: string, param: string = ''): void {
    if (route === '') {
      return;
    }
    // Unknown ids still open a placeholder NavDestination instead of failing.
    this.navStack.pushPathByName(route, param, true);
  }

  private routeTitle(route: string): string {
    const entry: SubPageEntry | null = SubPageRegistry.get().get(route);
    return entry === null ? route : Strings.t(entry.titleKey);
  }

  /**
   * API 26 immersive material is hardware-dependent. When unavailable (or
   * when the user chooses "none"), the floating bar keeps a solid surface
   * colour from the active palette instead of becoming transparent.
   */
  private glassOn(): boolean {
    return this.theme.navFloating() && this.theme.liquidGlass !== 'none' &&
      uiMaterial.isImmersiveMaterialSupported();
  }

  /** "none" (or a device without material support) keeps the floating
   * geometry but paints a solid dock instead of API 26 system material. */
  private solidFloating(): boolean {
    return this.theme.navFloating() && !this.glassOn();
  }

  private floatingBarMaterial(): uiMaterial.ImmersiveMaterial {
    return new uiMaterial.ImmersiveMaterial({
      style: this.theme.liquidGlass === 'ultra'
        ? uiMaterial.ImmersiveStyle.THICK
        : uiMaterial.ImmersiveStyle.REGULAR,
      materialColor: this.withAlpha(this.theme.colors.primaryContainer, '26'),
      colorInvert: false,
      applyShadow: true,
      interactive: true,
      lightEffect: {
        color: this.withAlpha(this.theme.colors.primary, '66')
      }
    });
  }

  /** Adds an ARGB alpha byte to a palette colour (#RRGGBB). */
  private withAlpha(hex: string, alpha: string): string {
    const clean: string = hex.charAt(0) === '#' ? hex.substring(1) : hex;
    if (clean.length === 8) {
      return '#' + alpha + clean.substring(2);
    }
    return '#' + alpha + clean;
  }

  // ---- builders -----------------------------------------------------------

  @Builder
  tabVisual(item: TabItem, index: number) {
    // HarmonyOS system apps style bottom navigation as one material surface:
    // the selected destination is expressed by accent colour + weight on the
    // icon AND label together. There is no per-item colour block behind the
    // icon, which would visually split the icon from its label.
    Stack() {
      SymbolGlyph(item.symbol)
        .fontSize(20)
        .fontWeight(this.activeTabIndex === index ? FontWeight.Medium : FontWeight.Regular)
        .fontColor([
          this.activeTabIndex === index ? this.theme.colors.primary : this.theme.colors.onSurfaceVariant
        ])
        .renderingStrategy(SymbolRenderingStrategy.SINGLE)
    }
    .width(40)
    .height(22)

    Text(this.localized(item.label, this.l10nRevision))
      .fontSize(this.theme.scaled(11))
      .fontWeight(this.activeTabIndex === index ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.activeTabIndex === index ? this.theme.colors.primary : this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .lineHeight(this.theme.scaled(14))
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
  }

  @Builder
  tabBarItem(item: TabItem, index: number) {
    Column({ space: 2 }) {
      this.tabVisual(item, index)
    }
    .width('100%')
    .height(44)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .accessibilityText(this.localized(item.label, this.l10nRevision))
    .accessibilitySelected(this.activeTabIndex === index)
    .onClick(() => {
      this.switchTab(item.key);
    })
  }

  @Builder
  solidDockItem(item: TabItem, index: number) {
    Column({ space: 2 }) {
      this.tabVisual(item, index)
    }
    .layoutWeight(1)
    .height(44)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .accessibilityText(this.localized(item.label, this.l10nRevision))
    .accessibilitySelected(this.activeTabIndex === index)
    .onClick(() => {
      this.switchTab(item.key);
    })
  }

  @Builder
  tabBody(key: string) {
    if (key === 'dashboard') {
      DashboardView()
    } else if (key === 'proxies') {
      ProxiesView()
    } else if (key === 'profiles') {
      ProfilesView()
    } else {
      ToolsView(this.toolsParams())
    }
  }

  @Builder
  mainTabs() {
    Stack({ alignContent: Alignment.Bottom }) {
      Tabs({
        barPosition: BarPosition.End,
        index: this.activeTabIndex,
        controller: this.tabsController
      }) {
        ForEach(this.tabs(), (item: TabItem, index: number) => {
          TabContent() {
            this.tabBody(item.key)
          }
          .tabBar(this.tabBarItem(item, index))
        }, (item: TabItem) => item.key)
      }
      .width('100%')
      .height('100%')
      .vertical(false)
      .scrollable(false)
      // API 26 floating style requires all three: End position, horizontal
      // orientation and barOverlap(true). The material path uses the native
      // floating bar; the solid fallback hides that bar and paints a custom
      // rounded dock over the same content area.
      .barOverlap(this.glassOn())
      .barMode(BarMode.Fixed)
      .barHeight(this.solidFloating() ? 0 : 50)
      .barBackgroundColor(this.glassOn() ? '#00000000' : this.theme.floatingColor())
      .barFloatingStyle(this.glassOn() ? {
        barWidth: {
          smallBarWidth: 288,
          mediumBarWidth: 320,
          largeBarWidth: 352
        },
        barSideMargin: 14,
        // Full-screen layout ends at the physical screen edge. Keep the dock
        // above the live gesture-indicator area; page content continues all
        // the way down behind the indicator with no extra mask or strip.
        barBottomMargin: this.bottomInsetVp + 10,
        // Floating Tabs ships with a default white/black bottom gradient
        // mask. It spans the whole width and reads as a separate strip over
        // the page, so disable it explicitly (transparent + zero height).
        maskColor: '#00000000',
        maskHeight: 0,
        adaptToHandedness: false,
        systemMaterial: this.floatingBarMaterial()
      } : undefined)
      .animationDuration(this.theme.tabAnimation === 'slide' ? 240 : 180)
      .onChange((index: number) => {
        if (index !== this.activeTabIndex) {
          this.activeTabIndex = index;
        }
      })
      .backgroundColor(this.theme.colors.background)

      if (this.solidFloating()) {
        this.solidDock()
      }
    }
    .width('100%')
    .height('100%')
    .padding({ bottom: this.theme.navFloating() ? 0 : this.bottomInsetVp })
    .backgroundColor(this.theme.floatingColor())
  }

  @Builder
  solidDock() {
    Column() {
      Row() {
        ForEach(this.tabs(), (item: TabItem, index: number) => {
          this.solidDockItem(item, index)
        }, (item: TabItem) => item.key)
      }
      .width('100%')
      .height(50)
      .padding({ left: 4, right: 4 })
      .borderRadius(25)
      .backgroundColor(this.theme.floatingColor())
      .shadow({
        radius: 12,
        color: this.theme.isDark ? '#50000000' : '#19000000',
        offsetY: 3
      })
      .clip(true)
      .alignItems(VerticalAlign.Center)
    }
    .width('86%')
    .constraintSize({ maxWidth: 352 })
    .padding({ bottom: this.bottomInsetVp + 10 })
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  subPageBody(route: string, param: string) {
    if (SubPageRegistry.get().get(route) !== null &&
      (SubPageRegistry.get().get(route) as SubPageEntry).builder !== null) {
      ((SubPageRegistry.get().get(route) as SubPageEntry).builder as WrappedBuilder<[SubPageArg]>)
        .builder(new SubPageArg(route, param))
    } else {
      EmptyState({
        title: this.routeTitle(route),
        description: Strings.t(K.serviceComingSoon)
      })
    }
  }

  @Builder
  destinationBuilder(route: string, param: Object) {
    NavDestination() {
      this.subPageBody(route, typeof param === 'string' ? param : '')
    }
    .title(this.routeTitle(route), {
      backgroundColor: this.theme.colors.background,
      barStyle: BarStyle.STANDARD
    })
    .backButtonIcon($r('sys.symbol.chevron_backward'))
    .backgroundColor(this.theme.colors.background)
    .onBackPressed(() => {
      // Embedded editors/resource hosts close first; returning false lets
      // Navigation pop this destination normally.
      return RouteBack.dispatch();
    })
  }

  build() {
    if (this.needsConsent) {
      // First-run disclaimer gate (D-2, FlClash `_handlerDisclaimer`): nothing
      // of the shell is mounted until the current DISCLAIMER_VERSION is accepted.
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
      .padding({ top: this.topInsetVp })
    } else {
      Stack() {
        Navigation(this.navStack) {
          Stack() {
            this.mainTabs()

            MoreSheet({
              visible: $moreVisible,
              onSelect: (route: string) => {
                this.push(route);
              }
            })
          }
          .width('100%')
          .height('100%')
        }
        .mode(NavigationMode.Stack)
        .hideTitleBar(true)
        .hideBackButton(true)
        .hideToolBar(true)
        .navDestination(this.destinationBuilder)
        .width('100%')
        .height('100%')
        .backgroundColor(this.theme.colors.background)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.theme.colors.background)
      .padding({ top: this.topInsetVp })
    }
  }
}
