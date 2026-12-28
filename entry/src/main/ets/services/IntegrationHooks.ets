/**
 * Integration bridges between workstreams (owned by the integration thread).
 *
 * WS2 × WS3 override contract (RecipeHooks.setOverrideProvider):
 *
 *   WS3's services/Recipe.ets defines
 *     type OverridePatchProvider = (profileId: string) => PatchEntry[]
 *     RecipeHooks.setOverrideProvider(provider)
 *   and services/ProfileApi.ets merges RecipeHooks.overridePatchOf(profile.id)
 *   into the Recipe patch before the host patch entries.
 *
 *   WS2's services/state/OverrideState.ets exposes
 *     OverrideState.get().getOverridePatch(profileId): OverrideRecipePatch | null
 *   whose `.entries` are PatchEntry WIRE JSON objects
 *     { op: 'replace' | 'merge', path: '/dns/fallback-filter/geoip', value }
 *   (JSON-pointer path, no conditions).
 *
 * This module converts WS2's wire entries into WS3 `PatchEntry` objects
 * (decoding the JSON pointer back into path segments) and installs the
 * provider with RecipeHooks.installIntegrationHooks() must be called once per
 * process AFTER AppStore.init(filesDir, ...) in BOTH processes that apply a
 * profile: EntryAbility (UI) and VpnExtension (extension process).
 */
import { OVERRIDE_DEFAULT_PROFILE, OverrideRecipePatch, OverrideState } from './state/OverrideState';
import { PatchCondition, PatchEntry, RecipeHooks } from './Recipe';

/** RFC 6901 JSON Pointer → path segments (inverse of Recipe.pointerOf). */
export function pointerSegments(pointer: string): string[] {
  const out: string[] = [];
  if (pointer === '' || pointer === '/') {
    return out;
  }
  const parts: string[] = pointer.split('/');
  const start: number = pointer.charAt(0) === '/' ? 1 : 0;
  for (let i = start; i < parts.length; i++) {
    // ~1 → '/' first, then ~0 → '~' (correct order for "~01" → "~1").
    out.push(parts[i].replace(new RegExp('~1', 'g'), '/').replace(new RegExp('~0', 'g'), '~'));
  }
  return out;
}

function conditionFromJson(raw: Object | undefined): PatchCondition | null {
  if (raw === undefined || raw === null || typeof raw !== 'object') {
    return null;
  }
  const rec = raw as Record<string, Object>;
  const pathRaw: Object | undefined = rec['path'];
  if (pathRaw === undefined || typeof pathRaw !== 'string') {
    return null;
  }
  const segments: string[] = pointerSegments(pathRaw as string);
  const isVal: Object | undefined = rec['is'];
  if (isVal !== undefined) {
    return PatchCondition.equals(segments, isVal);
  }
  const isNotVal: Object | undefined = rec['is-not'];
  if (isNotVal !== undefined) {
    return PatchCondition.isNot(segments, isNotVal);
  }
  return null;
}

/**
 * Converts one WS2 patch entry (PatchEntry.toJson wire JSON) into a WS3 Recipe
 * PatchEntry. Returns null for entries that cannot be represented (unknown op,
 * missing value).
 */
export function patchEntryFromJson(entry: Record<string, Object>): PatchEntry | null {
  const opRaw: Object | undefined = entry['op'];
  const pathRaw: Object | undefined = entry['path'];
  if (opRaw === undefined || typeof opRaw !== 'string' || pathRaw === undefined || typeof pathRaw !== 'string') {
    return null;
  }
  const op: string = opRaw as string;
  const segments: string[] = pointerSegments(pathRaw as string);
  const value: Object | undefined = entry['value'];
  const condition: PatchCondition | null = conditionFromJson(entry['if']);
  if (op === 'replace') {
    return value === undefined ? null : PatchEntry.replace(segments, value, condition);
  }
  if (op === 'merge') {
    return value === undefined ? null : PatchEntry.merge(segments, value);
  }
  if (op === 'delete') {
    return PatchEntry.delete(segments, condition);
  }
  if (op === 'fill') {
    return PatchEntry.fill(segments, condition);
  }
  if (op === 'prepend' || op === 'append') {
    if (value === undefined || !Array.isArray(value)) {
      return null;
    }
    const list: Object[] = value as Object[];
    return op === 'prepend' ? PatchEntry.prepend(segments, list) : PatchEntry.append(segments, list, condition);
  }
  return null;
}

/**
 * WS2 overrides for `profileId` converted to WS3 PatchEntry objects.
 *
 * Gap 10 / D-4: overrides edited while no profile was selected live in the
 * app-wide `'default'` bucket (`OVERRIDE_DEFAULT_PROFILE`). They are merged
 * here first, then the profile's own bucket — so a profile-specific value
 * overrides the app-wide one for the same key, and the default bucket always
 * reaches the recipe (FlClash's global override entries apply to every profile).
 */
export function overridePatchEntries(profileId: string): PatchEntry[] {
  const out: PatchEntry[] = [];
  const state: OverrideState = OverrideState.get();
  const seenDefault: Set<string> = new Set<string>();
  const addBucket = (bucket: string): void => {
    let patch: OverrideRecipePatch | null = null;
    try {
      patch = state.getOverridePatch(bucket);
    } catch (err) {
      patch = null;
    }
    if (patch === null) {
      return;
    }
    for (let i = 0; i < patch.entries.length; i++) {
      const raw: Record<string, Object> = patch.entries[i];
      const converted: PatchEntry | null = patchEntryFromJson(raw);
      if (converted === null) {
        continue;
      }
      if (bucket !== OVERRIDE_DEFAULT_PROFILE) {
        out.push(converted);
      } else {
        // Keep identical default entries once (an entry can come from both the
        // per-profile loop and the global UA/hosts sections of getOverridePatch).
        const key: string = JSON.stringify(converted.toJson());
        if (seenDefault.has(key)) {
          continue;
        }
        seenDefault.add(key);
        out.push(converted);
      }
    }
  };
  addBucket(OVERRIDE_DEFAULT_PROFILE);
  if (profileId !== '' && profileId !== OVERRIDE_DEFAULT_PROFILE) {
    addBucket(profileId);
  }
  return out;
}

/** Installs the WS2 → WS3 override provider on RecipeHooks (idempotent). */
export function installIntegrationHooks(): void {
  RecipeHooks.setOverrideProvider((profileId: string): PatchEntry[] => overridePatchEntries(profileId));
}
