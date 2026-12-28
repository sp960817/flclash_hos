/**
 * WS9 route registrations (Tools hub + infra pages).
 *
 * Integration calls `registerWs9Pages()` once at startup (after
 * registerBuiltInPages / registerAppSubPages, or from pages/SubPages.ets).
 * Re-registering an id replaces the existing entry, so 'tools' may override a
 * placeholder route.
 *
 * Routes:
 *   tools         → ToolsView (FlClash tools hub, 4th tab body)
 *   backup        → BackupPage (local zip + WebDAV backup/restore)
 *   access        → AccessPage (per-app VPN access control)
 *   about         → AboutPage
 *   disclaimer    → DisclaimerPage (terms + agree/restate dialog)
 *   developer     → DeveloperPage
 *   check_update  → CheckUpdatePage (GitHub releases)
 *
 * Navigation inside these pages goes through ToolsNav; the shell can wire its
 * push() with `ToolsNav.setHandler((route) => this.push(route))` or rely on
 * the ToolsViewParams.onOpen callback passed by Shell.
 */
import { SubPageArg, SubPageRegistry } from '../../services/SubPageRegistry';
import { Strings, K } from '../../services/Strings';
import { ToolsView, ToolsViewParams } from '../ToolsView';
import { AccessPage } from '../access/AccessPage';
import { BackupPage } from './BackupPage';
import { AboutPage } from './AboutPage';
import { DisclaimerPage } from './DisclaimerPage';
import { DeveloperPage } from './DeveloperPage';
import { CheckUpdatePage } from './CheckUpdatePage';

@Builder
export function toolsPageBuilder(_arg: SubPageArg) {
  ToolsView(toolsRouteParams())
}

function toolsRouteParams(): ToolsViewParams {
  const p: ToolsViewParams = new ToolsViewParams();
  p.title = Strings.t(K.tools);
  return p;
}

@Builder
export function backupPageBuilder(_arg: SubPageArg) {
  BackupPage()
}

@Builder
export function accessPageBuilder(_arg: SubPageArg) {
  AccessPage()
}

@Builder
export function aboutPageBuilder(_arg: SubPageArg) {
  AboutPage()
}

@Builder
export function disclaimerPageBuilder(_arg: SubPageArg) {
  // Normal view: the terms are read-only (FlClash `DisclaimerView()` without
  // requireConsent). The first-run Agree bar belongs to the Shell gate.
  DisclaimerPage({ requireConsent: false })
}

@Builder
export function developerPageBuilder(_arg: SubPageArg) {
  DeveloperPage()
}

@Builder
export function checkUpdatePageBuilder(_arg: SubPageArg) {
  CheckUpdatePage()
}

/** Idempotent: registers the WS9 routes (re-registering replaces). */
export function registerWs9Pages(): void {
  const reg: SubPageRegistry = SubPageRegistry.get();
  reg.registerRoute('tools', K.tools, wrapBuilder(toolsPageBuilder), $r('app.media.ic_tab_tools'));
  reg.registerRoute('backup', K.backupAndRestore, wrapBuilder(backupPageBuilder), $r('app.media.ic_tools_backup'));
  reg.registerRoute('access', K.accessControl, wrapBuilder(accessPageBuilder), $r('app.media.ic_tools_access'));
  reg.registerRoute('about', K.about, wrapBuilder(aboutPageBuilder), $r('app.media.ic_tools_about'));
  reg.registerRoute('disclaimer', K.disclaimer, wrapBuilder(disclaimerPageBuilder), $r('app.media.ic_tools_disclaimer'));
  reg.registerRoute('developer', K.developerMode, wrapBuilder(developerPageBuilder), $r('app.media.ic_tools_developer'));
  reg.registerRoute('check_update', K.checkUpdate, wrapBuilder(checkUpdatePageBuilder), $r('app.media.ic_tools_update'));
}
