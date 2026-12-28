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
 *   Re-registering an id replaces the entry, so a workstream may also override a
 *   built-in placeholder (e.g. 'usage', 'resources') by registering its own id
 *   with the same route string.
 */
import { SubPageRegistry } from '../services/SubPageRegistry';

export function registerAppSubPages(): void {
  // ---- APPEND-ONLY route registrations below (one per workstream) ----
}
