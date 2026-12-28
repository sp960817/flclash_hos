/**
 * SettingsView — FlClash-style settings page on the WS1 kit (WS2 rewrite).
 *
 * Replaces the legacy flat form (TUN toggle + port + theme/language) with the
 * FlClash settings hub:
 *   - a core status card (state + owner from AppStore);
 *   - 外观与语言: Theme → WS1 ThemePage (SubPageRegistry 'theme'), Language →
 *     WS1 LanguagePage ('language') when those routes exist;
 *   - 核心与网络: General, TUN, DNS, Sniffer, NTP, Hosts, User agents, Port,
 *     On-demand, Core overrides → WS2 routes (components/settings/register.ets).
 *
 * Navigation: WS2's nested stack (Ws2Nav) — SettingsView binds the handler
 * while mounted and renders the pushed route with a back header through
 * Ws2NestedFrame. Pages opened directly from elsewhere (Tools hub …) bind
 * their own host (Ws2PageHost), so every link works from either entry point.
 */
import { ThemeManager, ThemeSnapshot } from '../services/ThemeManager';
import { Strings, K } from '../services/Strings';
import { AppStore } from '../services/AppStore';
import { SettingsState } from '../services/state/SettingsState';
import { OverrideState } from '../services/state/OverrideState';
import { SubPageRegistry } from '../services/SubPageRegistry';
import { Ws2Nav, Ws2NestedFrame } from './settings/Ws2Nav';
import { registerWs2Pages } from './settings/register';
import { Card } from './common/Card';
import { SectionHeader } from './common/SectionHeader';
import { ListRow } from './common/ListRow';
import { Glyph } from './common/Glyph';

@Component
export struct SettingsView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State stack: string[] = [];
  @State params: string[] = [];
  @State rev: number = 0;
  @State coreState: string = 'disconnected';
  @State coreDetail: string = '';
  @State coreOwner: string = 'none';
  @State vpnActive: boolean = false;
  @State modeText: string = '--';
  @State mixedPort: number = 0;
  private unsub: (() => void) | null = null;
  private settings: SettingsState = SettingsState.get();

  aboutToAppear(): void {
    // Idempotent: guarantees the WS2 routes exist even before the integration
    // thread appends registerWs2Pages() to pages/SubPages.ets.
    registerWs2Pages();
    Ws2Nav.set((route: string, param: string) => {
      this.push(route, param);
    });
    this.unsub = AppStore.get().subscribe(() => {
      this.sync();
    });
    this.sync();
    this.settings.refresh();
  }

  aboutToDisappear(): void {
    Ws2Nav.set(null);
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private sync(): void {
    const store: AppStore = AppStore.get();
    this.rev = this.rev + 1;
    this.coreState = store.coreState;
    this.coreDetail = store.coreDetail;
    this.coreOwner = store.coreOwner;
    this.vpnActive = store.vpnActive;
    const g = this.settings.general;
    if (g !== null) {
      this.modeText = g.mode !== '' ? g.mode : '--';
      this.mixedPort = g.mixedPort;
    }
  }

  private push(route: string, param: string): void {
    const next: string[] = this.stack.slice();
    next.push(route);
    const nextParams: string[] = this.params.slice();
    nextParams.push(param);
    this.stack = next;
    this.params = nextParams;
  }

  private pop(): void {
    if (this.stack.length === 0) {
      return;
    }
    this.stack = this.stack.slice(0, this.stack.length - 1);
    this.params = this.params.slice(0, this.params.length - 1);
  }

  private topRoute(): string {
    return this.stack.length > 0 ? this.stack[this.stack.length - 1] : '';
  }

  private topParam(): string {
    return this.params.length > 0 ? this.params[this.params.length - 1] : '';
  }

  private hasRoute(route: string): boolean {
    return SubPageRegistry.get().has(route);
  }

  private open(route: string, param: string = ''): void {
    // INT2: override routes (general/tun/dns/sniffer/ntp/hosts/general_override)
    // are keyed by profile id in OverrideState; default to the selected profile
    // so WS3's RecipeHooks provider picks the entries up for that profile.
    Ws2Nav.open(route, param !== '' ? param : AppStore.get().selectedProfileId);
  }

  private coreLabel(): string {
    if (this.coreState === 'connected') {
      return 'connected · ' + this.coreOwner;
    }
    return this.coreState !== '' ? this.coreState : 'disconnected';
  }

  @Builder
  statusCard() {
    Card({ inset: 14, fill: 'container' }) {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Glyph({
            icon: $r('app.media.ic_tab_dashboard'),
            iconSize: 20,
            tint: this.coreState === 'connected' ? this.theme.colors.success : this.theme.colors.outline
          })
          Text('Core')
            .fontSize(this.theme.scaled(15))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
          Blank()
          Text(this.coreLabel())
            .fontSize(this.theme.scaled(13))
            .fontColor(this.coreState === 'connected' ? this.theme.colors.success : this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.coreDetail !== '') {
          Text(this.coreDetail)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        Row({ space: 12 }) {
          Text('mode ' + this.modeText)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
          Text('mixedPort ' + (this.coreState === 'connected' ? this.mixedPort.toString() : '--'))
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
          Text('vpn ' + (this.vpnActive ? 'on' : 'off'))
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  settingsList() {
    Scroll() {
      Column({ space: 4 }) {
        this.statusCard()

        SectionHeader({ title: Strings.t(K.theme) + ' · ' + Strings.t(K.language) })
        Card({ inset: 8 }) {
          Column() {
            if (this.hasRoute('theme')) {
              ListRow({
                title: Strings.t(K.theme),
                subtitle: Strings.t(K.themeMode) + ': ' + this.theme.themeMode,
                icon: $r('app.media.ic_theme'),
                onTap: () => {
                  this.open('theme');
                }
              })
            }
            if (this.hasRoute('language')) {
              ListRow({
                title: Strings.t(K.language),
                icon: $r('app.media.ic_language'),
                onTap: () => {
                  this.open('language');
                }
              })
            }
          }
          .width('100%')
        }

        SectionHeader({ title: Strings.t(K.general) + ' · TUN · DNS' })
        Card({ inset: 8 }) {
          Column() {
            ListRow({
              title: Strings.t(K.general),
              subtitle: 'userAgent · delayTestTimeout · port · Hosts · auth · controller',
              icon: $r('app.media.ic_settings'),
              onTap: () => {
                this.open('general');
              }
            })
            ListRow({
              title: 'TUN',
              subtitle: 'config.patch tun · local TUN params · TUN overrides',
              icon: $r('app.media.ic_resources'),
              onTap: () => {
                this.open('tun');
              }
            })
            ListRow({
              title: 'DNS',
              subtitle: 'DnsOverrideKey · 31 keys → Recipe patch',
              icon: $r('app.media.ic_requests'),
              onTap: () => {
                this.open('dns');
              }
            })
            ListRow({
              title: Strings.t(K.sniffer),
              subtitle: '11 keys → Recipe patch',
              icon: $r('app.media.ic_requests'),
              onTap: () => {
                this.open('sniffer');
              }
            })
            ListRow({
              title: 'NTP',
              subtitle: '6 keys → Recipe patch',
              icon: $r('app.media.ic_requests'),
              onTap: () => {
                this.open('ntp');
              }
            })
            ListRow({
              title: 'Hosts',
              subtitle: 'map → Recipe patch /hosts merge',
              icon: $r('app.media.ic_edit'),
              onTap: () => {
                this.open('hosts');
              }
            })
            ListRow({
              title: Strings.t(K.userAgent),
              value: OverrideState.get().effectiveGlobalUa(),
              icon: $r('app.media.ic_edit'),
              onTap: () => {
                this.open('user_agents');
              }
            })
            ListRow({
              title: Strings.t(K.port),
              value: this.coreState === 'connected' ? this.mixedPort.toString() : '',
              icon: $r('app.media.ic_settings'),
              onTap: () => {
                this.open('port');
              }
            })
            ListRow({
              title: Strings.t(K.overrideEntries) + ' · ' + Strings.t(K.core),
              subtitle: Strings.t(K.generalOverrideDesc),
              icon: $r('app.media.ic_edit'),
              onTap: () => {
                this.open('general_override');
              }
            })
            ListRow({
              title: Strings.t(K.onDemand),
              subtitle: 'local only (not supported by VpnExtensionAbility)',
              icon: $r('app.media.ic_more'),
              onTap: () => {
                this.open('ondemand');
              }
            })
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 28 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  build() {
    Stack() {
      if (this.stack.length === 0) {
        this.settingsList()
      } else {
        Ws2NestedFrame({
          route: this.topRoute(),
          param: this.topParam(),
          onBack: () => {
            this.pop();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
