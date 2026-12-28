/**
 * Built-in sub-page routes for the shell + the registration entry point.
 *
 * Shell.aboutToAppear() calls registerBuiltInPages() and then
 * registerAppSubPages() (pages/SubPages.ets). Later workstreams add their own
 * routes in pages/SubPages.ets — append a builder + one
 * SubPageRegistry.get().registerRoute(id, titleKey, wrapBuilder(builder), icon)
 * line there (see the recipe in that file / docs/ARCHITECTURE.md §6.3); do not
 * edit this file.
 *
 * D-6: the legacy WS1 views (RulesView, SettingsView, ToolsPlaceholder) were
 * removed. 'settings' is gone (the Tools "General" row and WS2's settings hub
 * use 'general' → WS2 GeneralPage); 'rules' is gone too (FlClash v0.9.7 has no
 * standalone Rules page — rule.list feeds the connection detail via WS5, and
 * editable rules live per-profile in the WS3/WS2 editors). The remaining
 * built-ins below are the shell-level routes that WS workstreams override
 * ('requests', 'resources', 'logs', 'usage') or keep ('theme', 'language').
 */
import { SubPageArg, SubPageRegistry } from '../services/SubPageRegistry';
import { Strings, K } from '../services/Strings';
import { ConnectionsView } from './ConnectionsView';
import { LogsView } from './LogsView';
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
export function themePageBuilder(_arg: SubPageArg) {
  ThemePage()
}

@Builder
export function languagePageBuilder(_arg: SubPageArg) {
  LanguagePage()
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
  reg.registerRoute('theme', K.theme, wrapBuilder(themePageBuilder), $r('app.media.ic_theme'));
  reg.registerRoute('language', K.language, wrapBuilder(languagePageBuilder), $r('app.media.ic_language'));
}
