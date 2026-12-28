/**
 * WS3b route registration. Integration calls `registerWs3bPages()` (e.g.
 * appended in pages/SubPages.ets via a one-line import + call — this file is
 * owned by WS3b and registers its own routes):
 *
 *   'editor'         — YAML / script editor page (EditorSession)
 *   'rule_form'      — added rules list + rule editor + presets (RuleFormSession)
 *   'filter_form'    — request filters list + filter editor (FilterFormSession)
 *   'custom_profile' — custom profile builder (proxies / groups / rules /
 *                      providers / dialers / YAML preview + save)
 */
import { SubPageArg, SubPageRegistry } from '../../services/SubPageRegistry';
import { K } from '../../services/Strings';
import { EditorPage } from './EditorPage';
import { RuleFormPage } from './RuleFormPage';
import { FilterFormPage } from './FilterFormPage';
import { CustomProfilePage } from '../customprofile/CustomProfilePage';

@Builder
export function editorPageBuilder(_arg: SubPageArg) {
  EditorPage()
}

@Builder
export function ruleFormPageBuilder(_arg: SubPageArg) {
  RuleFormPage()
}

@Builder
export function filterFormPageBuilder(_arg: SubPageArg) {
  FilterFormPage()
}

@Builder
export function customProfilePageBuilder(arg: SubPageArg) {
  CustomProfilePage({ profileId: arg.param })
}

/** Idempotent: re-registering a route replaces its entry. */
export function registerWs3bPages(): void {
  const reg: SubPageRegistry = SubPageRegistry.get();
  reg.registerRoute('editor', K.edit, wrapBuilder(editorPageBuilder), $r('app.media.ic_edit'));
  reg.registerRoute('rule_form', K.addedRules, wrapBuilder(ruleFormPageBuilder), $r('app.media.ic_edit'));
  reg.registerRoute('filter_form', K.filters, wrapBuilder(filterFormPageBuilder), $r('app.media.ic_settings'));
  reg.registerRoute('custom_profile', K.customProfile, wrapBuilder(customProfilePageBuilder),
    $r('app.media.ic_resources'));
}
