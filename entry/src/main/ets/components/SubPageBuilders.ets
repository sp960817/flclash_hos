/**
 * Built-in sub-page routes for the shell + the registration entry point.
 *
 * Shell.aboutToAppear() calls registerBuiltInPages() and then
 * registerAppSubPages() (pages/SubPages.ets). Later workstreams add their own
 * routes in pages/SubPages.ets — append a builder + one
 * SubPageRegistry.get().registerRoute(id, titleKey, wrapBuilder(builder), icon)
 * line there (see the recipe in that file / docs/ARCHITECTURE.md §6.3); do not
 * edit this file.
 */
import { SubPageArg, SubPageRegistry } from '../services/SubPageRegistry';
import { Strings, K } from '../services/Strings';
import { ConnectionsView } from './ConnectionsView';
import { LogsView } from './LogsView';
import { RulesView } from './RulesView';
import { SettingsView } from './SettingsView';
import { ThemePage } from './ThemePage';
import { LanguagePage } from './LanguagePage';
import { EmptyState } from './common/EmptyState';

@Builder
export function requestsPageBuilder(_arg: SubPageArg) {
  ConnectionsView()
}

@Builder
export function resourcesPageBuilder(_arg: SubPageArg) {
  EmptyState({
    title: Strings.t(K.resources),
    description: Strings.t(K.serviceComingSoon),
    icon: $r('app.media.ic_resources')
  })
}

@Builder
export function logsPageBuilder(_arg: SubPageArg) {
  LogsView()
}

@Builder
export function usagePageBuilder(_arg: SubPageArg) {
  EmptyState({
    title: Strings.t(K.trafficUsage),
    description: Strings.t(K.serviceComingSoon),
    icon: $r('app.media.ic_usage')
  })
}

@Builder
export function settingsPageBuilder(_arg: SubPageArg) {
  SettingsView()
}

@Builder
export function themePageBuilder(_arg: SubPageArg) {
  ThemePage()
}

@Builder
export function languagePageBuilder(_arg: SubPageArg) {
  LanguagePage()
}

@Builder
export function rulesPageBuilder(_arg: SubPageArg) {
  RulesView()
}

/** Idempotent: registers the WS1 built-in routes once. */
export function registerBuiltInPages(): void {
  const reg: SubPageRegistry = SubPageRegistry.get();
  if (reg.has('requests')) {
    return;
  }
  reg.registerRoute('requests', K.requests, wrapBuilder(requestsPageBuilder), $r('app.media.ic_requests'));
  reg.registerRoute('resources', K.resources, wrapBuilder(resourcesPageBuilder), $r('app.media.ic_resources'));
  reg.registerRoute('logs', K.logs, wrapBuilder(logsPageBuilder), $r('app.media.ic_logs'));
  reg.registerRoute('usage', K.trafficUsage, wrapBuilder(usagePageBuilder), $r('app.media.ic_usage'));
  reg.registerRoute('settings', K.settings, wrapBuilder(settingsPageBuilder), $r('app.media.ic_settings'));
  reg.registerRoute('theme', K.theme, wrapBuilder(themePageBuilder), $r('app.media.ic_theme'));
  reg.registerRoute('language', K.language, wrapBuilder(languagePageBuilder), $r('app.media.ic_language'));
  reg.registerRoute('rules', K.rules, wrapBuilder(rulesPageBuilder), $r('app.media.ic_logs'));
}
