/**
 * Recipe model — port of FlClash v0.9.7 `lib/common/recipe.dart` (P15 / F11, WS3).
 *
 * Wire shape (concord pin `crates/config/src/compose.rs`, `compose/entry.rs`):
 *   Recipe {
 *     source: { path, inbounds?: false, system?: false },
 *     script?: string,            // absolute path of the script file
 *     providers?: string,         // absolute path of the providers override file
 *     "host-effects"?: false,
 *     patch?: [ { op: replace|merge|delete|fill|prepend|append,
 *                 path: "/json/pointer",
 *                 value?: <json>,                    // absent for delete / fill
 *                 if?: { path, is: <json> | "is-not": <json> } } ]
 *   }
 * Sent as `config.apply { source: { compose: { compose: Recipe, selection, options,
 * tailscaleInbound, host? } } }` or `profile.preview { compose: Recipe, sections?, document? }`.
 *
 * Pure module (no HarmonyOS imports).
 */
import { RpcParams } from './JsonRpc';

export type PatchOp = 'replace' | 'merge' | 'delete' | 'fill' | 'prepend' | 'append';

/** JSON `null` as an `Object` slot value (RpcParams holds Object; null is a valid JSON value). */
function jsonNull(): Object {
  const parsed: Object | null = JSON.parse('null');
  return parsed as Object;
}

/** JSON Pointer of `segments` (RFC 6901 escaping of `~` and `/`), FlClash `pointerOf`. */
export function pointerOf(segments: string[]): string {
  let out: string = '';
  for (const segment of segments) {
    out += '/' + segment.replace(new RegExp('~', 'g'), '~0').replace(new RegExp('/', 'g'), '~1');
  }
  return out;
}

/** A condition on the value at `path`: equals (`is`) or differs (`is-not`). */
export class PatchCondition {
  path: string = '';
  value: Object | null = null;
  equal: boolean = true;

  constructor(segments: string[], value: Object | null, equal: boolean) {
    this.path = pointerOf(segments);
    this.value = value;
    this.equal = equal;
  }

  static equals(segments: string[], value: Object | null): PatchCondition {
    return new PatchCondition(segments, value, true);
  }

  static isNot(segments: string[], value: Object | null): PatchCondition {
    return new PatchCondition(segments, value, false);
  }

  toJson(): RpcParams {
    const out: RpcParams = {};
    out['path'] = this.path;
    out[this.equal ? 'is' : 'is-not'] = this.value === null ? jsonNull() : this.value;
    return out;
  }
}

/** One patch operation of a Recipe (`PatchEntry` in recipe.dart). */
export class PatchEntry {
  op: PatchOp = 'replace';
  path: string = '';
  /** `undefined` = absent from the wire (delete / fill). */
  value: Object | undefined = undefined;
  condition: PatchCondition | null = null;

  private constructor(op: PatchOp, segments: string[], value: Object | undefined, condition: PatchCondition | null) {
    this.op = op;
    this.path = pointerOf(segments);
    this.value = value;
    this.condition = condition;
  }

  static replace(segments: string[], value: Object, condition: PatchCondition | null = null): PatchEntry {
    return new PatchEntry('replace', segments, value, condition);
  }

  static merge(segments: string[], value: Object): PatchEntry {
    return new PatchEntry('merge', segments, value, null);
  }

  static delete(segments: string[], condition: PatchCondition | null = null): PatchEntry {
    return new PatchEntry('delete', segments, undefined, condition);
  }

  static fill(segments: string[], condition: PatchCondition | null = null): PatchEntry {
    return new PatchEntry('fill', segments, undefined, condition);
  }

  static prepend(segments: string[], value: Object[]): PatchEntry {
    return new PatchEntry('prepend', segments, value, null);
  }

  static append(segments: string[], value: Object[], condition: PatchCondition | null = null): PatchEntry {
    return new PatchEntry('append', segments, value, condition);
  }

  /** Wire JSON: `{op, path, value?, if?}` — value is omitted for delete/fill. */
  toJson(): RpcParams {
    const out: RpcParams = {};
    out['op'] = this.op;
    out['path'] = this.path;
    if (this.op !== 'delete' && this.op !== 'fill') {
      out['value'] = this.value === undefined ? jsonNull() : this.value;
    }
    if (this.condition !== null) {
      out['if'] = this.condition.toJson();
    }
    return out;
  }
}

export const MATCH_OUTBOUND: string = 'match';

/**
 * `outboundRef`: with no candidate and no `otherwise`, the core drops the rule or key
 * that holds it. `otherwise` mirrors recipe.dart `outboundRef(candidates, otherwise)`.
 */
export function outboundRef(candidates: string[], otherwise: string | null = null): RpcParams {
  const out: RpcParams = {};
  out['outbound'] = candidates;
  if (otherwise !== null) {
    out['otherwise'] = otherwise;
  }
  return out;
}

/** Default DNS section FlClash patches in when a profile does not turn DNS on (recipe.dart). */
export function defaultDnsSection(): RpcParams {
  const out: RpcParams = {};
  out['enable'] = true;
  out['enhanced-mode'] = 'fake-ip';
  out['fake-ip-range'] = '28.0.0.0/8';
  out['fake-ip-filter'] = [
    '+.stun.*.*', '+.stun.*.*.*', '+.stun.*.*.*.*', '+.stun.*.*.*.*.*',
    'lens.l.google.com', '*.n.n.srv.nintendo.net', '+.stun.playstation.net',
    'xbox.*.*.microsoft.com', '*.*.xboxlive.com', '*.msftncsi.com',
    '*.msftconnecttest.com', '*.mcdn.bilivideo.cn', 'WORKGROUP'
  ];
  out['nameserver'] = ['223.5.5.5', '119.29.29.29', '8.8.4.4', '1.0.0.1', 'system://'];
  return out;
}

/** FlClash `inboundConfigOf`: the inbound ports/authentication a host patches in. */
export function inboundConfigOf(mixedPort: number, port: number, socksPort: number, redirPort: number,
  tproxyPort: number, allowLan: boolean, authentication: string[], transparentRedir: boolean,
  transparentTproxy: boolean): RpcParams {
  const out: RpcParams = {};
  out['mixed-port'] = mixedPort;
  out['port'] = port;
  out['socks-port'] = socksPort;
  out['redir-port'] = transparentRedir ? redirPort : 0;
  out['tproxy-port'] = transparentTproxy ? tproxyPort : 0;
  out['allow-lan'] = allowLan;
  out['authentication'] = authentication;
  out['skip-auth-prefixes'] = [] as string[];
  return out;
}

/**
 * `_ruleEntries` of recipe.dart: added rules are inserted after the script runs and
 * ahead of the profile's own rules (`PatchEntry.prepend(['rules'], rules)`). The
 * Core creates the `/rules` list when the profile has none. Empty list → no entry.
 */
export function addedRulesPatch(addedRules: string[]): PatchEntry | null {
  const items: Object[] = [];
  for (const rule of addedRules) {
    const raw: string = rule.trim();
    if (raw !== '') {
      items.push(raw);
    }
  }
  if (items.length === 0) {
    return null;
  }
  return PatchEntry.prepend(['rules'], items);
}

/** The Recipe of a profile source (`sourceRecipeOf` in recipe.dart). */
export class Recipe {
  /** Path of the profile file (`source.path`). */
  source: string = '';
  /** Remote subscriptions: false unless the user trusts the profile's own inbounds. */
  inbounds: boolean = true;
  /** Remote subscriptions: false (the host's system settings win). */
  system: boolean = true;
  /** Script file path (`script`), '' = none. */
  script: string = '';
  /** Providers override file path (`providers`), '' = none. */
  providers: string = '';
  hostEffects: boolean = true;
  patch: PatchEntry[] = [];

  constructor(source: string, inbounds: boolean = true, system: boolean = true) {
    this.source = source;
    this.inbounds = inbounds;
    this.system = system;
  }

  static ofSource(path: string): Recipe {
    return new Recipe(path, true, true);
  }

  withPatch(patch: PatchEntry[], hostEffects: boolean): Recipe {
    const next: Recipe = new Recipe(this.source, this.inbounds, this.system);
    next.script = this.script;
    next.providers = this.providers;
    next.hostEffects = hostEffects;
    next.patch = patch;
    return next;
  }

  /** Same as FlClash `Recipe.toJson()` (sparse: optional/false fields omitted). */
  toJson(): RpcParams {
    const source: RpcParams = {};
    source['path'] = this.source;
    if (!this.inbounds) {
      source['inbounds'] = false;
    }
    if (!this.system) {
      source['system'] = false;
    }
    const out: RpcParams = {};
    out['source'] = source;
    if (this.script !== '') {
      out['script'] = this.script;
    }
    if (this.providers !== '') {
      out['providers'] = this.providers;
    }
    if (!this.hostEffects) {
      out['host-effects'] = false;
    }
    if (this.patch.length > 0) {
      const entries: RpcParams[] = [];
      for (const entry of this.patch) {
        entries.push(entry.toJson());
      }
      out['patch'] = entries;
    }
    return out;
  }
}

/**
 * Override-provider contract (WS2 `services/state/OverrideState.ets` / integration):
 *
 *   RecipeHooks.setOverrideProvider((profileId) => overrideState.getOverridePatch(profileId));
 *
 * `getOverridePatch(profileId)` returns the per-profile override edits (DNS / sniffer /
 * NTP / hosts / general override keys …) as `PatchEntry[]`; ProfileApi merges them into
 * the Recipe patch before the host patch entries it is given. Without a provider the
 * recipe simply has no override entries.
 */
export type OverridePatchProvider = (profileId: string) => PatchEntry[];

export class RecipeHooks {
  private static overrideProvider: OverridePatchProvider | null = null;

  // Installed in both processes. Keep device secrets out of preview/export recipes.
  // Before a profile switch commits, selectedProfileId still points at the old profile.
  // The exact compose object carries its target by identity, never through JSON.
  private static targets: WeakMap<RpcParams, string> = new WeakMap<RpcParams, string>();
  private static devicePatch: ((profileId: string) => PatchEntry[]) | null = null;
  private static optionsProvider: (() => RpcParams) | null = null;
  private static inboundProvider: (() => RpcParams) | null = null;

  static setApplyProviders(patch: (profileId: string) => PatchEntry[], options: () => RpcParams, inbound: () => RpcParams): void {
    RecipeHooks.devicePatch = patch;
    RecipeHooks.optionsProvider = options;
    RecipeHooks.inboundProvider = inbound;
  }

  static forProfile(recipe: RpcParams, profileId: string): RpcParams {
    RecipeHooks.targets.set(recipe, profileId);
    return recipe;
  }

  static forApply(recipe: RpcParams, mitm: RpcParams | null = null): RpcParams {
    const out: RpcParams = {};
    for (const key of Object.keys(recipe)) {
      out[key] = recipe[key];
    }
    const patch: Object[] = Array.isArray(recipe['patch']) ? (recipe['patch'] as Object[]).slice() : [];
    const entries: PatchEntry[] = RecipeHooks.devicePatch === null ? [] : RecipeHooks.devicePatch(
      RecipeHooks.targets.get(recipe) ?? '');
    for (const entry of entries) {
      if (mitm === null || entry.path !== '/mitm') {
        patch.push(entry.toJson());
      }
    }
    if (mitm !== null) {
      patch.push(PatchEntry.replace(['mitm'], mitm).toJson());
    }
    if (patch.length > 0) {
      out['patch'] = patch;
    }
    return out;
  }

  static applyOptions(): RpcParams {
    return RecipeHooks.optionsProvider === null ? {} : RecipeHooks.optionsProvider();
  }

  static tailscaleInbound(): RpcParams {
    return RecipeHooks.inboundProvider === null ? {} : RecipeHooks.inboundProvider();
  }

  static setOverrideProvider(provider: OverridePatchProvider | null): void {
    RecipeHooks.overrideProvider = provider;
  }

  static hasOverrideProvider(): boolean {
    return RecipeHooks.overrideProvider !== null;
  }

  static overridePatchOf(profileId: string): PatchEntry[] {
    if (RecipeHooks.overrideProvider === null) {
      return [];
    }
    try {
      return RecipeHooks.overrideProvider(profileId);
    } catch (err) {
      return [];
    }
  }
}

/**
 * `sourceRecipeOf`: the Recipe for a profile before host patches.
 * Remote (url) profiles lose their inbounds and system sections unless trusted;
 * a bound script/providers file that no longer exists still goes to the core
 * (the core refuses it, so the profile never runs as if it had none).
 */
export function sourceRecipeOf(profilePath: string, type: string, trustInbounds: boolean,
  scriptPath: string = '', providersPath: string = ''): Recipe {
  const remote: boolean = type === 'url';
  const recipe: Recipe = new Recipe(profilePath, !remote || trustInbounds, !remote);
  recipe.script = scriptPath;
  recipe.providers = providersPath;
  return recipe;
}
