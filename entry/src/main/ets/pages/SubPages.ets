/**
 * Sub-page route manifest — the ONE place a feature workstream adds a sub-page.
 * (INT1 reconciliation: WS1's services/SubPageRegistry.ets is the single canonical
 * registry; the former SUB_PAGES/findSubPage array from WS0 was removed.)
 *
 * Flow:
 *   components/Shell.ets (aboutToAppear)
 *     -> registerBuiltInPages()   [components/SubPageBuilders.ets: shell routes]
 *     -> registerAppSubPages()    [this file: app/feature routes, append-only]
 *   Shell renders a pushed route (Shell.push(id)) by looking up
 *   SubPageRegistry.get().get(id) -> titleKey (Strings.t) + WrappedBuilder<[SubPageArg]>.
 *
 * RECIPE — APPEND-ONLY: add ONE block per workstream at the END of
 * registerAppSubPages(), never edit or reorder earlier blocks (keeps parallel
 * merges conflict-free):
 *
 *   1. In your own component file, export a global builder taking SubPageArg:
 *
 *        @Builder
 *        export function generalPageBuilder(_arg: SubPageArg) {
 *          GeneralPage()
 *        }
 *
 *   2. Import it here, then append one line inside registerAppSubPages():
 *
 *        SubPageRegistry.get().registerRoute('general', K.general,
 *            wrapBuilder(generalPageBuilder), $r('app.media.ic_settings'));
 *
 *      - id:       route string pushed by Shell.push(route) / MoreSheet / ToolsPlaceholder
 *      - titleKey: K.* key from services/Strings.ets (title bar = Strings.t(titleKey))
 *      - builder:  wrapBuilder(<global @Builder function>) (null -> placeholder page)
 *      - icon:     Resource or null
 *
 * Re-registering an id replaces the entry, so a workstream may also override a
 * built-in placeholder (e.g. 'usage', 'resources') by registering its own id
 * with the same route string.
 */
import { SubPageRegistry } from '../services/SubPageRegistry';
import { registerWs2Pages } from '../components/settings/register';
import { registerWs3Pages } from '../components/profiles/register';
import { registerWs3bPages } from '../components/editor/register';
import { registerWs4Pages } from '../components/proxies/register';
import { registerWs5Pages } from '../components/requests/register';
import { registerWs6Pages } from '../components/dashboard/register';
import { registerWs7Pages } from '../components/mitm/register';
import { registerWs8Pages } from '../components/mesh/register';
import { registerWs9Pages } from '../components/tools/register';

export function registerAppSubPages(): void {
  // ---- APPEND-ONLY route registrations below (one per workstream) ----
  // Wave-2 workstreams, registered in landing order after the WS1 built-ins so
  // later registers override the shell placeholders ('resources', 'usage',
  // 'requests', 'tools'). Every register*Pages() is idempotent.
  registerWs2Pages(); // settings: general, tun, tun_override, dns, sniffer, ntp, hosts, user_agents, port, ondemand, general_override
  registerWs3Pages(); // profiles: profile_edit, profile_preview, profile_override, profile_resources, resources (override)
  registerWs3bPages(); // editors: editor, rule_form, filter_form, custom_profile
  registerWs4Pages(); // proxies: proxies_providers
  registerWs5Pages(); // requests: requests (override), requests_memory, connection_detail, dns_query, exchange_detail
  registerWs6Pages(); // dashboard/usage/ip: dashboard_edit, usage (override), ip_quality
  registerWs7Pages(); // mitm: mitm, mitm_module_editor, mitm_exchanges
  registerWs8Pages(); // mesh: tailscale, tailscale_status
  registerWs9Pages(); // tools: tools, backup, access, about, disclaimer, developer, check_update
}
