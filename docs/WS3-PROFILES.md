# WS3 — Profiles & subscriptions (integration notes)

Branch `ws/ws3`. Owns `components/ProfilesView.ets` (rewrite), `components/profiles/*`,
`services/ProfileApi.ets`, `services/Recipe.ets`, `services/models/ProfileModels.ets`,
`services/state/ProfilesState.ets`.

## Integration checklist

1. **Routes** — append one line at the end of `registerAppSubPages()` in `pages/SubPages.ets`:

   ```ts
   import { registerWs3Pages } from '../components/profiles/register';
   // inside registerAppSubPages():
   registerWs3Pages();
   ```

   `registerWs3Pages()` registers (idempotent, re-register replaces):
   `profile_edit` (K.edit), `profile_preview` (K.preview), `profile_override` (K.extend),
   `profile_resources` (K.profileResources) and **`resources`** (K.resources — fills the
   shell's built-in placeholder, like FlClash's ProfileResourcesView), and calls
   `ProfilesState.ensure()` (registers the `'profiles'` FeatureState on AppStore).

2. **Permissions** — add to `entry/src/main/module.json5` `requestPermissions`:

   ```json5
   {"name": "ohos.permission.CAMERA", "reason": "$string:module_desc", "usedScene": {"abilities": ["EntryAbility"], "when": "inuse"}}
   ```

   CAMERA is for `@kit.ScanKit` `scanBarcode.startScanForResult` (QR import). "Import from
   clipboard" needs no permission: the add-profile sheet shows an ArkUI security component
   `PasteButton` whose onClick receives a one-time pasteboard read grant
   (`PasteButtonOnClickResult.SUCCESS`) and then calls `readClipboardText()`. No
   `READ_PASTEBOARD` ACL permission is requested.

3. **OverrideState → Recipe contract (WS2)** — `services/Recipe.ets` exports:

   ```ts
   export type OverridePatchProvider = (profileId: string) => PatchEntry[];
   RecipeHooks.setOverrideProvider((profileId) => overrideState.getOverridePatch(profileId));
   ```

   `getOverridePatch(profileId)` returns the per-profile override edits as `PatchEntry[]`
   (`PatchEntry.replace/merge/delete/fill/prepend/append`, conditions `PatchCondition.equals/isNot`,
   `outboundRef`, `defaultDnsSection`, `inboundConfigOf` helpers are all exported by
   `services/Recipe.ets`). They are merged into the Recipe patch before the host patch entries;
   without a provider the Recipe simply has no override entries (the extend page shows that
   state honestly). Call `RecipeHooks.setOverrideProvider(...)` once at startup (e.g. in the
   OverrideState's `attach`).

4. **Recipe apply** — `ProfilesState.applyProfile(id)` selects the profile and applies it via
   `ProfileApi.applyProfileWithRecipe(profile, RecipeOptions, selection)` →
   `ConcordCore.get().applyCompose(recipe.toJson(), selection)` =
   `config.apply {source:{compose:{compose:Recipe, selection, options:{}, tailscaleInbound:{}}}}`.
   It falls back to `AppStore.applyProfile(id)` (whole apply) only on RpcError kind
   `unsupported`. The extension process (`AppStore.applySelectedForCore`) still applies
   `source.whole`; to keep parity for url profiles (inbounds stripped unless `trustInbounds`)
   and for script/providers/override patches, the extension should call
   `await ProfilesState.ensure().applySelectedForCore()` (WS3) instead of
   `AppStore.applySelectedForCore()` — same selection seeding, Recipe compose apply, falls
   back to whole apply when the core answers `unsupported`.

## Files

| File | Purpose |
| --- | --- |
| `services/models/ProfileModels.ets` | SubscriptionInfo (`subscription-userinfo` parse), ProfileMeta, ProfileInspect, ProfilePreview, ProviderInfo, RuleSetInfo, share-link detection, formatters |
| `services/Recipe.ets` | Recipe / PatchEntry / PatchCondition / pointerOf / outboundRef / defaultDnsSection / inboundConfigOf / `sourceRecipeOf` / `RecipeHooks` |
| `services/ProfileApi.ets` | HTTP fetch + header parse, file picker, ScanKit QR, clipboard, convert.*, ruleSet.*, geo.update, provider.*, profile.inspect/preview, config.validate, `applyProfileWithRecipe` |
| `services/state/ProfilesState.ets` | FeatureState `'profiles'`: metas, order, selection, import/update/auto-update timer, apply |
| `components/profiles/*` | Card, Add sheet, Options sheet, Edit / Preview / Extend / Resources pages, RouteHost + ProfileNav, register |
