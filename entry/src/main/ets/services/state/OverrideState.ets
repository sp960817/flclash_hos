/**
 * OverrideState — per-profile FlClash-style override entries (WS2).
 *
 * FlClash v0.9.7 lets a profile (or the app-wide patch) "override" DNS,
 * Sniffer, NTP, TUN and a few top-level keys: the user picks a key, edits its
 * value, and the picked keys are written over the profile by the Recipe
 * `patch` (lib/common/recipe.dart `recipePatchOf` → `_overrideEntries`).
 *
 * This store persists, in filesDir/overrides.json:
 *   {
 *     "profiles": { "<profileId>": { "<flat key>": <value>, ... } },
 *     "globalUa": "<user agent>" | "",
 *     "userAgents": ["..."]
 *   }
 * Flat keys are `<section>.<flclash path>` (see ConfigModels.ets):
 *   'dns.enable', 'dns.fallback-filter.geoip', 'sniffer.sniff.HTTP',
 *   'ntp.server', 'tun.mtu', 'general.unified-delay', and the special
 *   'hosts' -> Record<string,string> (domain -> "ip ip" text).
 *
 * ---- Contract: getOverridePatch(profileId) --------------------------------
 *   const p: OverrideRecipePatch | null = getOverridePatch(profileId);
 *   if (p !== null) { recipe.patch = [...ownEntries, ...p.entries]; }
 *   // or:  const json: Record<string, Object> = p.toJson();  // { patch: [...] }
 *
 *   p.entries is the FlClash Recipe `patch` array (lib/common/recipe.dart
 *   PatchEntry.toJson):
 *     { op: 'replace', path: '/dns/enable', value: true }
 *     { op: 'replace', path: '/dns/fallback-filter/geoip', value: true }
 *     { op: 'replace', path: '/sniffer/sniff/HTTP', value: { ports: ['80'] } }
 *     { op: 'merge',   path: '/hosts', value: { 'example.com': ['1.2.3.4'] } }
 *     { op: 'replace', path: '/global-ua', value: 'clash-verge/v2.4.2' }
 *   Entries only use `replace` / `merge` (no conditions), so they can be
 *   appended to the WS3 recipe patch in any order as long as WS3's own
 *   entries do not also write `/dns`, `/sniffer`, `/ntp`, `/tun/mtu..`,
 *   `/hosts`, `/global-ua`, `/test-url`, `/unified-delay`, `/tcp-concurrent`,
 *   `/ipv6`.
 *
 *   Returns null when the profile has no override entries at all.
 * ---------------------------------------------------------------------------
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { AppStore } from '../AppStore';
import { FeatureHost, FeatureState } from './FeatureState';
import { overrideKeyPatchPath, DEFAULT_USER_AGENTS, DEFAULT_GLOBAL_UA, isTunNumericListKey }
  from '../models/ConfigModels';

export const OVERRIDE_DEFAULT_PROFILE: string = 'default';
export const OVERRIDE_HOSTS_KEY: string = 'hosts';

/** The Recipe `patch` fragment produced by the WS2 overrides. */
export class OverrideRecipePatch {
  /** PatchEntry JSON objects (FlClash PatchEntry.toJson). */
  entries: Record<string, Object>[] = [];

  /** `{ patch: [...] }` — spread into the Recipe JSON (`recipe.patch`). */
  toJson(): Record<string, Object> {
    const out: Record<string, Object> = {};
    out['patch'] = this.entries;
    return out;
  }

  isEmpty(): boolean {
    return this.entries.length === 0;
  }
}

export class OverrideState extends FeatureState {
  readonly key: string = 'overrides';
  private static inst: OverrideState | null = null;

  static get(): OverrideState {
    if (OverrideState.inst === null) {
      OverrideState.inst = new OverrideState();
      AppStore.get().registerFeature(OverrideState.inst);
    }
    return OverrideState.inst;
  }

  private host: FeatureHost | null = null;
  private filesDir: string = '';
  private loaded: boolean = false;
  /** profileId -> flat key -> value. */
  private profiles: Record<string, Record<string, Object>> = {};
  private globalUaValue: string = '';
  private userAgentsValue: string[] = DEFAULT_USER_AGENTS.slice();

  attach(host: FeatureHost): void {
    this.host = host;
    if (host.filesDir !== '' && !this.loaded) {
      this.loadFrom(host.filesDir);
    }
  }

  dispose(): void {
    this.host = null;
    if (OverrideState.inst === this) {
      OverrideState.inst = null;
    }
  }

  private render(): void {
    if (this.host !== null) {
      this.host.requestRender('settings');
    }
  }

  // ---- persistence --------------------------------------------------------

  private path(): string {
    return this.filesDir + '/overrides.json';
  }

  private loadFrom(filesDir: string): void {
    this.filesDir = filesDir;
    this.loaded = true;
    try {
      if (!fs.accessSync(this.path())) {
        return;
      }
      const text: string = fs.readTextSync(this.path());
      const parsed = JSON.parse(text) as Record<string, Object>;
      if (parsed === null || typeof parsed !== 'object') {
        return;
      }
      const profsRaw: Object | undefined = parsed['profiles'];
      if (profsRaw !== undefined && profsRaw !== null) {
        const profs = profsRaw as Record<string, Object>;
        const ids: string[] = Object.keys(profs);
        for (let i = 0; i < ids.length; i++) {
          const vals = profs[ids[i]] as Record<string, Object>;
          if (vals !== null && typeof vals === 'object') {
            const clean: Record<string, Object> = {};
            const ks: string[] = Object.keys(vals);
            for (let j = 0; j < ks.length; j++) {
              clean[ks[j]] = vals[ks[j]];
            }
            this.profiles[ids[i]] = clean;
          }
        }
      }
      const ua: Object | undefined = parsed['globalUa'];
      if (ua !== undefined && typeof ua === 'string') {
        this.globalUaValue = ua as string;
      }
      const agents: Object | undefined = parsed['userAgents'];
      if (agents !== undefined && Array.isArray(agents)) {
        const list: string[] = [];
        const arr = agents as Object[];
        for (let i = 0; i < arr.length; i++) {
          if (typeof arr[i] === 'string') {
            list.push(arr[i] as string);
          }
        }
        this.userAgentsValue = list;
      }
    } catch (err) {
      // corrupt overrides.json: start empty
    }
  }

  /** Loads lazily from the AppStore filesDir when attach ran before init. */
  private ensureLoaded(): void {
    if (!this.loaded) {
      const dir: string = this.host !== null ? this.host.filesDir : AppStore.get().filesDir;
      if (dir !== '') {
        this.loadFrom(dir);
      }
    }
  }

  private save(): void {
    this.ensureLoaded();
    if (this.filesDir === '') {
      return;
    }
    try {
      const payload: Record<string, Object> = {};
      payload['profiles'] = this.profiles;
      payload['globalUa'] = this.globalUaValue;
      payload['userAgents'] = this.userAgentsValue;
      const file = fs.openSync(this.path(), fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      try {
        fs.writeSync(file.fd, JSON.stringify(payload));
      } finally {
        fs.closeSync(file);
      }
    } catch (err) {
      // best effort; values stay in memory
    }
  }

  private normalizeProfileId(profileId: string): string {
    return profileId === '' ? OVERRIDE_DEFAULT_PROFILE : profileId;
  }

  // ---- profile override values --------------------------------------------

  valuesOf(profileId: string): Record<string, Object> {
    this.ensureLoaded();
    const id: string = this.normalizeProfileId(profileId);
    const found: Record<string, Object> | undefined = this.profiles[id];
    return found !== undefined ? found : {};
  }

  get(profileId: string, key: string): Object | null {
    const vals: Record<string, Object> = this.valuesOf(profileId);
    const v: Object | undefined = vals[key];
    return v !== undefined ? v : null;
  }

  has(profileId: string, key: string): boolean {
    return this.get(profileId, key) !== null;
  }

  keysOf(profileId: string): string[] {
    return Object.keys(this.valuesOf(profileId));
  }

  hasAny(profileId: string): boolean {
    const vals: Record<string, Object> = this.valuesOf(profileId);
    for (const k of Object.keys(vals)) {
      if (k.substring(0, 1) !== '_') {
        return true;
      }
    }
    return false;
  }

  set(profileId: string, key: string, value: Object): void {
    this.ensureLoaded();
    const id: string = this.normalizeProfileId(profileId);
    let vals: Record<string, Object> | undefined = this.profiles[id];
    if (vals === undefined) {
      vals = {};
      this.profiles[id] = vals;
    }
    vals[key] = value;
    this.save();
    this.render();
  }

  remove(profileId: string, key: string): void {
    this.ensureLoaded();
    const id: string = this.normalizeProfileId(profileId);
    const vals: Record<string, Object> | undefined = this.profiles[id];
    if (vals === undefined) {
      return;
    }
    // ArkTS has no `delete` operator: rebuild the record without `key`.
    const next: Record<string, Object> = {};
    const ks: string[] = Object.keys(vals);
    for (let i = 0; i < ks.length; i++) {
      if (ks[i] !== key) {
        next[ks[i]] = vals[ks[i]];
      }
    }
    this.profiles[id] = next;
    this.save();
    this.render();
  }

  clearProfile(profileId: string): void {
    this.ensureLoaded();
    const id: string = this.normalizeProfileId(profileId);
    this.profiles[id] = {};
    this.save();
    this.render();
  }

  /** Moves a profile's overrides when the profile is renamed/re-identified (WS3). */
  copyProfile(fromId: string, toId: string): void {
    this.ensureLoaded();
    const from: Record<string, Object> | undefined = this.profiles[this.normalizeProfileId(fromId)];
    if (from === undefined) {
      return;
    }
    this.profiles[this.normalizeProfileId(toId)] = from;
    this.save();
    this.render();
  }

  // ---- app-level user agents (S8) ------------------------------------------

  /** FlClash `appSettingProvider.userAgents` (local list). */
  userAgents(): string[] {
    this.ensureLoaded();
    return this.userAgentsValue.slice();
  }

  setUserAgents(list: string[]): void {
    this.ensureLoaded();
    this.userAgentsValue = list.slice();
    this.save();
    this.render();
  }

  /** FlClash `patchClashConfig.globalUa` → Recipe `/global-ua` ('' = core default). */
  globalUa(): string {
    this.ensureLoaded();
    return this.globalUaValue;
  }

  setGlobalUa(ua: string): void {
    this.ensureLoaded();
    this.globalUaValue = ua.trim();
    this.save();
    this.render();
  }

  /** The user agent currently in force: picked value, else the default. */
  effectiveGlobalUa(): string {
    const v: string = this.globalUa();
    return v !== '' ? v : DEFAULT_GLOBAL_UA;
  }

  // ---- hosts (S7) ----------------------------------------------------------

  /** domain -> raw value text ("1.2.3.4 5.6.7.8"). */
  hosts(profileId: string): Record<string, string> {
    const raw: Object | null = this.get(profileId, OVERRIDE_HOSTS_KEY);
    const out: Record<string, string> = {};
    if (raw === null || typeof raw !== 'object') {
      return out;
    }
    const rec = raw as Record<string, Object>;
    const keys: string[] = Object.keys(rec);
    for (let i = 0; i < keys.length; i++) {
      out[keys[i]] = String(rec[keys[i]]);
    }
    return out;
  }

  setHosts(profileId: string, hosts: Record<string, string>): void {
    if (Object.keys(hosts).length === 0) {
      this.remove(profileId, OVERRIDE_HOSTS_KEY);
      return;
    }
    this.set(profileId, OVERRIDE_HOSTS_KEY, hosts);
  }

  // ---- Recipe patch ---------------------------------------------------------

  /**
   * Builds the FlClash Recipe `patch` fragment for a profile's WS2 overrides.
   * Returns null when nothing is picked. See the file header for the contract.
   */
  getOverridePatch(profileId: string): OverrideRecipePatch | null {
    const vals: Record<string, Object> = this.valuesOf(profileId);
    const keys: string[] = Object.keys(vals);
    const patch: OverrideRecipePatch = new OverrideRecipePatch();

    // 1. top-level general overrides (FlClash `_generalEntries`)
    for (const k of keys) {
      if (k.indexOf('general.') === 0) {
        pushReplace(patch, overrideKeyPatchPath(k), vals[k]);
      }
    }
    // 2. tun (ProfileTun override keys; uid / port lists are numbers in FlClash)
    for (const k of keys) {
      if (k.indexOf('tun.') === 0) {
        let tv: Object = vals[k];
        if (isTunNumericListKey(k) && Array.isArray(tv)) {
          tv = toNumberList(tv as Object[]);
        }
        pushReplace(patch, overrideKeyPatchPath(k), tv);
      }
    }
    // 3. sniffer (nested sniff groups become `/sniffer/sniff/<PROTO>` objects)
    for (const k of keys) {
      if (k.indexOf('sniffer.') === 0) {
        const sniff: Object | null = sniffNestedObject(k, vals[k]);
        if (sniff !== null) {
          pushReplace(patch, overrideKeyPatchPath(k), sniff);
        } else if (k.indexOf('sniffer.sniff.') !== 0) {
          pushReplace(patch, overrideKeyPatchPath(k), vals[k]);
        }
      }
    }
    // 4. global-ua (user agents page)
    const ua: string = this.globalUa();
    if (ua !== '') {
      pushReplace(patch, '/global-ua', ua);
    }
    // 5. hosts → merge (FlClash `PatchEntry.merge(['hosts'], {domain: [ip, ...]})`)
    const hostMap: Record<string, string> = this.hosts(profileId);
    const hostKeys: string[] = Object.keys(hostMap);
    if (hostKeys.length > 0) {
      const merged: Record<string, Object> = {};
      for (let i = 0; i < hostKeys.length; i++) {
        merged[hostKeys[i]] = splitHostValue(hostMap[hostKeys[i]]);
      }
      const entry: Record<string, Object> = {};
      entry['op'] = 'merge';
      entry['path'] = '/hosts';
      entry['value'] = merged;
      patch.entries.push(entry);
    }
    // 6. dns (FlClash `_dnsAndNtpEntries`: nameserver emptied = not sent)
    for (const k of keys) {
      if (k.indexOf('dns.') === 0) {
        if (k === 'dns.nameserver' && !nonEmptyList(vals[k])) {
          continue;
        }
        pushReplace(patch, overrideKeyPatchPath(k), vals[k]);
      }
    }
    // 7. ntp
    for (const k of keys) {
      if (k.indexOf('ntp.') === 0) {
        pushReplace(patch, overrideKeyPatchPath(k), vals[k]);
      }
    }
    return patch.entries.length > 0 ? patch : null;
  }
}

/** Module-level convenience: `getOverridePatch(profileId)` (WS3 recipe integration). */
export function getOverridePatch(profileId: string): OverrideRecipePatch | null {
  return OverrideState.get().getOverridePatch(profileId);
}

/** `{ patch: [...] }` or null. */
export function getOverridePatchJson(profileId: string): Record<string, Object> | null {
  const p: OverrideRecipePatch | null = getOverridePatch(profileId);
  return p !== null ? p.toJson() : null;
}

// ---- helpers -----------------------------------------------------------------

function pushReplace(patch: OverrideRecipePatch, path: string, value: Object): void {
  const entry: Record<string, Object> = {};
  entry['op'] = 'replace';
  entry['path'] = path;
  entry['value'] = value;
  patch.entries.push(entry);
}

function nonEmptyList(value: Object): boolean {
  if (Array.isArray(value)) {
    return (value as Object[]).length > 0;
  }
  return value !== null && value !== undefined && value !== '';
}

/** ['80', '443'] → [80, 443] (FlClash ProfileTun includeUid / excludeSrcPort … are int lists). */
function toNumberList(list: Object[]): number[] {
  const out: number[] = [];
  for (let i = 0; i < list.length; i++) {
    const n: number = Number(list[i]);
    if (isFinite(n)) {
      out.push(Math.floor(n));
    }
  }
  return out;
}

/** "1.2.3.4 5.6.7.8" / "1.2.3.4, 5.6.7.8" → ['1.2.3.4', '5.6.7.8'] (FlClash splitByMultipleSeparators). */
export function splitHostValue(text: string): string[] {
  const out: string[] = [];
  const parts: string[] = text.split(/[\s,]+/);
  for (let i = 0; i < parts.length; i++) {
    const v: string = parts[i].trim();
    if (v !== '') {
      out.push(v);
    }
  }
  return out;
}

/**
 * The patch value of a nested sniff group (`sniffer.sniff.HTTP`):
 * FlClash SnifferConfig {ports: [...], override-destination?: bool}.
 * Returns null when neither ports nor an override choice is set.
 */
export function sniffNestedObject(key: string, raw: Object | null): Record<string, Object> | null {
  if (key.indexOf('sniffer.sniff.') !== 0 || raw === null || typeof raw !== 'object') {
    return null;
  }
  const rec = raw as Record<string, Object>;
  const out: Record<string, Object> = {};
  const portsRaw: Object | undefined = rec['ports'];
  let portCount: number = 0;
  if (portsRaw !== undefined && Array.isArray(portsRaw)) {
    const arr: string[] = [];
    const src = portsRaw as Object[];
    for (let i = 0; i < src.length; i++) {
      arr.push(String(src[i]));
    }
    portCount = arr.length;
    out['ports'] = arr;
  }
  const od: Object | undefined = rec['override-destination'];
  const hasOd: boolean = od !== undefined && od !== null;
  if (hasOd) {
    out['override-destination'] = od as boolean;
  }
  if (portCount === 0 && !hasOd) {
    return null;
  }
  return out;
}
