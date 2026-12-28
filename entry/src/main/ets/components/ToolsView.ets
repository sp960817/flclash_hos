/**
 * Tools tab hub (FlClash v0.9.7 `lib/views/tools.dart`).
 *
 * Same role as the removed WS1 ToolsPlaceholder; integration mounts
 * `ToolsView(this.toolsParams())` in Shell (see ToolsViewParams) or pushes the
 * registered 'tools' route.
 *
 * Sections:
 *   coreGroup — General, TUN, DNS, Sniffer, NTP, Hosts, User-Agent,
 *               Access control, Tailscale, MITM
 *   settings  — Language, Theme, Backup & restore
 *   other     — Disclaimer, Developer, About, Check update
 *
 * Every row pushes a SubPageRegistry route id; a row whose route is not
 * registered is shown disabled ("service coming soon") instead of failing.
 * Route ids: 'general', 'tun', 'dns', 'sniffer', 'ntp', 'hosts',
 * 'user_agents', 'access', 'tailscale', 'mitm', 'language', 'theme', 'backup',
 * 'disclaimer', 'developer', 'about', 'check_update'.
 */
import { ThemeManager, ThemeSnapshot } from '../services/ThemeManager';
import { Strings, K } from '../services/Strings';
import { Card } from './common/Card';
import { SectionHeader } from './common/SectionHeader';
import { ListRow } from './common/ListRow';
import { ToolsNav } from './tools/ToolsNav';

export class ToolsViewParams {
  title: string = '';
  moreTitle: string = '';
  /** Opens the More sheet (Requests / Resources / Logs / Usage). */
  onOpenMore: () => void = () => {
  };
  /** Pushes a sub-page route from SubPageRegistry. */
  onOpen: (route: string) => void = (route: string) => {
    ToolsNav.open(route);
  };
}

class ToolRow {
  label: string = '';
  /** Route candidates in priority order; first registered wins. */
  routes: string[] = [];
  icon: Resource;

  constructor(label: string, routes: string[], icon: Resource) {
    this.label = label;
    this.routes = routes;
    this.icon = icon;
  }
}

@Component
struct ToolsViewBody {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  params: ToolsViewParams = new ToolsViewParams();

  private resolve(routes: string[]): string {
    return ToolsNav.resolve(routes);
  }

  private open(routes: string[]): void {
    const id: string = this.resolve(routes);
    if (id !== '') {
      this.params.onOpen(id);
    }
  }

  private coreRows(): ToolRow[] {
    return [
      new ToolRow(Strings.t(K.general), ['general'], $r('app.media.ic_settings')),
      new ToolRow(Strings.t(K.tun), ['tun'], $r('app.media.ic_tools_tun')),
      new ToolRow('DNS', ['dns'], $r('app.media.ic_tools_dns')),
      new ToolRow(Strings.t(K.sniffer), ['sniffer'], $r('app.media.ic_tools_sniffer')),
      new ToolRow('NTP', ['ntp'], $r('app.media.ic_tools_ntp')),
      new ToolRow('Hosts', ['hosts'], $r('app.media.ic_tools_hosts')),
      new ToolRow('User-Agent', ['user_agents'], $r('app.media.ic_tools_user_agent')),
      new ToolRow(Strings.t(K.accessControl), ['access'], $r('app.media.ic_tools_access')),
      new ToolRow('Tailscale', ['tailscale'], $r('app.media.ic_tools_tailscale')),
      new ToolRow('MITM', ['mitm'], $r('app.media.ic_tools_mitm'))
    ];
  }

  private appRows(): ToolRow[] {
    return [
      new ToolRow(Strings.t(K.language), ['language'], $r('app.media.ic_language')),
      new ToolRow(Strings.t(K.theme), ['theme'], $r('app.media.ic_theme')),
      new ToolRow(Strings.t(K.backupAndRestore), ['backup'], $r('app.media.ic_tools_backup'))
    ];
  }

  private otherRows(): ToolRow[] {
    return [
      new ToolRow(Strings.t(K.disclaimer), ['disclaimer'], $r('app.media.ic_tools_disclaimer')),
      new ToolRow(Strings.t(K.developerMode), ['developer'], $r('app.media.ic_tools_developer')),
      new ToolRow(Strings.t(K.about), ['about'], $r('app.media.ic_tools_about')),
      new ToolRow(Strings.t(K.checkUpdate), ['check_update'], $r('app.media.ic_tools_update'))
    ];
  }

  @Builder
  rowItem(row: ToolRow) {
    ListRow({
      title: row.label,
      subtitle: this.resolve(row.routes) === '' ? Strings.t(K.serviceComingSoon) : '',
      icon: row.icon,
      disabled: this.resolve(row.routes) === '',
      showChevron: this.resolve(row.routes) !== '',
      onTap: () => {
        this.open(row.routes);
      }
    })
  }

  @Builder
  section(title: string, rows: ToolRow[]) {
    Column() {
      SectionHeader({ title: title, inset: 4 })
      Card({ inset: 12, cornerRadius: 20 }) {
        Column() {
          ForEach(rows, (row: ToolRow) => {
            this.rowItem(row)
          }, (row: ToolRow) => row.label)
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16 })
  }

  build() {
    Column() {
      // Fixed header — the title and the 更多 entry stay reachable while the list scrolls.
      Row() {
        Text(this.params.title !== '' ? this.params.title : Strings.t(K.tools))
          .fontSize(this.theme.scaled(30))
          .fontWeight(700)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .letterSpacing(-0.5)
          .layoutWeight(1)
        if (this.params.moreTitle !== '') {
          Button({ type: ButtonType.Capsule, stateEffect: true }) {
            Row({ space: 4 }) {
              SymbolGlyph($r('sys.symbol.ellipsis_circle'))
                .fontSize(20)
                .fontColor([this.theme.colors.onPrimaryContainer])
                .renderingStrategy(SymbolRenderingStrategy.MULTIPLE_OPACITY)
              Text(this.params.moreTitle)
                .fontSize(this.theme.scaled(14))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onPrimaryContainer)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
            }
            .padding({ left: 10, right: 14 })
            .alignItems(VerticalAlign.Center)
          }
          .height(40)
          .padding(0)
          .borderRadius(20)
          .backgroundColor(this.theme.colors.primaryContainer)
          .accessibilityText(this.params.moreTitle)
          .onClick(() => {
            this.params.onOpenMore();
          })
        }
      }
      .width('100%')
      .padding({ left: 18, right: 14, top: 10, bottom: 6 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column() {
          this.section(Strings.t(K.coreGroup), this.coreRows())
          this.section(Strings.t(K.settings), this.appRows())
          this.section(Strings.t(K.other), this.otherRows())
        }
        .width('100%')
        .padding({ bottom: this.theme.navFloating() ? 108 : 28 })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}

@Builder
export function ToolsView(params: ToolsViewParams) {
  ToolsViewBody({ params: params })
}

/** Default params for the registered 'tools' route (no More sheet callback). */
export function defaultToolsParams(): ToolsViewParams {
  const p: ToolsViewParams = new ToolsViewParams();
  p.title = Strings.t(K.tools);
  return p;
}
