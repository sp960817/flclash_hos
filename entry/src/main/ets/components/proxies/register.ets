/**
 * WS4 sub-page registration (docs/ARCHITECTURE.md §6.3).
 *
 * The integration thread calls `registerWs4Pages()` from pages/SubPages.ets.
 * Registered ids:
 *   - 'proxies_providers' → ProvidersPage (external proxy/rule providers:
 *     provider.list/get/update/healthCheck/sideLoad).
 * The proxy definition is a bottom sheet on the Proxies page (not a route):
 * long-press a node card → proxy.definition {name} → ProxyDefinitionSheet.
 */
import { SubPageArg, SubPageRegistry } from '../../services/SubPageRegistry';
import { K } from '../../services/Strings';
import { ProvidersPage } from './ProvidersPage';

@Builder
export function providersPageBuilder(_arg: SubPageArg) {
  ProvidersPage()
}

/** Idempotent (registerRoute replaces an existing entry). */
export function registerWs4Pages(): void {
  SubPageRegistry.get().registerRoute(
    'proxies_providers',
    K.providers,
    wrapBuilder(providersPageBuilder),
    $r('app.media.ic_tab_proxies')
  );
}
