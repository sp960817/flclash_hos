# WS3b — Editors & builders (YAML/script editor, rule form, filter form, custom profile builder)

New files only (branch `ws/ws3b`); no shared files edited. Integration wires the
routes by calling `registerWs3bPages()` once (e.g. imported and called at the
end of `registerAppSubPages()` in `pages/SubPages.ets`):

```ts
import { registerWs3bPages } from '../components/editor/register';
// inside registerAppSubPages():
registerWs3bPages();
```

Routes registered (id → page / title key):

| id | page | title key |
| --- | --- | --- |
| `editor` | `components/editor/EditorPage.ets` | `K.edit` |
| `rule_form` | `components/editor/RuleFormPage.ets` | `K.addedRules` |
| `filter_form` | `components/editor/FilterFormPage.ets` | `K.filters` |
| `custom_profile` | `components/customprofile/CustomProfilePage.ets` | `K.customProfile` |

## Sessions (`services/state/EditorState.ets`)

A sub-page receives no constructor arguments through `SubPageRegistry`
(`WrappedBuilder<[SubPageArg]>`), so callers hand work over with a singleton and
then push the route with their own `onOpen` callback (`Shell.push(id)`):

```ts
// YAML / script editor (WS3 override/script editors, WS7 MITM module editor, WS2 hosts editor)
EditorSession.open({
  title: 'Override',            // shown inside the page; route title stays localized
  language: 'yaml',             // 'yaml' | 'javascript' | 'json' | 'text'
  text: currentText,
  readOnly: false,              // optional
  lineNumbers: true,            // optional
  onSave: (text: string) => { /* persist */ },
  onCancel: () => { /* optional, called when backing out */ }
});
onOpen('editor');               // Shell.push('editor')

// Added rules list + rule editor + presets (profile override)
RuleFormSession.open({
  title: 'Added rules',         // optional
  rules: existingRules,         // RuleDef[] (copied)
  targets: ['PROXY', 'auto'],   // optional; when omitted the page falls back to
                                // AppStore.groups names + rule.list targets; built-ins
                                // (DIRECT/REJECT/REJECT-DROP/PASS/PASS-RULE/COMPATIBLE/GLOBAL)
                                // are always appended
  onSave: (rules: RuleDef[]) => { /* store rule.rawValue() list */ }
});
onOpen('rule_form');

// Request filters (FlClash Filter {label, regex})
FilterFormSession.open({
  filters: existingFilters,     // FilterDef[]
  onSave: (filters: FilterDef[]) => { /* persist */ }
});
onOpen('filter_form');

// Custom profile builder — self-contained route; draft persists across visits
CustomProfileSession.ensureDraft(true); // optional reset
onOpen('custom_profile');
```

Pages pop themselves with `ShellBack.dispatch()` after save/cancel.

## Custom profile save

`EditorApi.saveCustomProfile(name, yaml)` saves through
`AppStore.addProfileFromContent(name, yaml, 'inline', '')`, which writes the same
storage format the existing profile store uses (so WS3's ProfilesView/state
reads it unchanged):

- `<filesDir>/profiles/<uuid>.yaml` — the generated profile YAML
- `<filesDir>/profiles.json` — `{"profiles":[{"id","name","type":"inline","path","url":"","selected":false,"updatedAt"}],"selectedId":""}`

`EditorApi.saveCustomProfile(name, yaml, filesDir)` (explicit dir) writes those
two files directly without touching the in-memory store. WS3/integration can
also call `EditorApi.buildProfileYaml(draft)` itself and hand the YAML to its
own store.

## Concord RPCs used (`services/EditorApi.ets`)

- `validate.proxies {proxies:[object]}` → `{issues:[{index,message}]}` (index → message map)
- `validate.filters {filters:[string]}` → same issue shape
- `convert.encodeLinks {proxies:[object]}` → `{links:[string]}`
- `convert.decodeLinks {lines:[string]}` → `{results:[[object]]}`

When the core is not connected these calls reject; the pages report
"unavailable (core not connected)" and, for filters, proceed without the check
(matching FlClash's `checkFilters` returning null).

## Matched vs simplified

- Editor: TextArea-based monospace editor, line-number gutter, undo/redo text
  history (cap 100), find next/prev + selection of the current match via
  `TextAreaController.setTextSelection`, replace / replace all, read-only mode,
  discard confirmation. Simplified: no syntax highlighting / tree-sitter
  parsing / completion popups / relaxed-YAML schema checks / highlight of all
  matches / auto-indent.
- Rule form: action picker (all 33 `addedRuleActions`), content, target picker
  (built-ins + groups/providers/proxies + custom exit), `no-resolve` / `src`
  switches for `hasParams` actions, payload validation (`NETWORK`, number
  ranges, `DSCP`), all 7 `RulePreset`s with identical raw rules, invalid-target
  markers. Simplified: payload error texts are English literals for the
  network/range cases (empty-field messages are localized).
- Filters: label + regex list with backtick-part display, client-side sample
  test, `validate.filters` check before save. FlClash's Filter model has only
  label + regex (no action enum), so none was added.
- Custom profile builder: proxies (ss/vmess/vless/trojan/socks5/http/hysteria2/tuic),
  link import/export, validate.proxies, groups (select/url-test/fallback/
  load-balance/relay, members + `use`), rules, proxy/rule providers
  (http/file/inline), dialers (written into proxy fields `dialer-proxy`,
  `interface-name`, `routing-mark`, `mptcp`), YAML preview + save. Simplified:
  no icon/override editors, no dialer loop detection, no extra proxy option
  fields beyond the form (decoded link proxies keep their fields unless edited).
