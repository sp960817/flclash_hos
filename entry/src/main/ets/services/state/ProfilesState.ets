/**
 * ProfilesState — WS3 reactive state for the Profiles tab (FeatureState key 'profiles').
 *
 * Owns what AppStore's ProfileItem does not carry: subscription userinfo, auto-update
 * settings, trustInbounds, script/providers binding, display order and selection, all
 * persisted to `<filesDir>/profiles_meta.json` (AppStore keeps owning profiles.json and
 * the profile files). It also runs the in-app auto-update scheduler (foreground timer;
 * HarmonyOS background execution is restricted — due profiles are also checked when
 * the UI connects to a core / the state attaches).
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { AppStore } from '../AppStore';
import { providerDirectory } from '../ProviderDirectory';
import { FeatureHost, FeatureState } from './FeatureState';
import { ProfileItem } from '../Models';
import { Strings, K } from '../Strings';
import {
  DEFAULT_AUTO_UPDATE_MINUTES,
  IconSet,
  IconSetJson,
  ProfileMeta,
  ProfileMetaJson,
  ProfilesMetaFile,
  ScriptEntry,
  ScriptEntryJson,
  SubscriptionInfo,
  defaultLabelForUrl,
  isHttpUrl,
  isShareLink,
  parseIconSet
} from '../models/ProfileModels';
import { FilterDef, FilterDefJson } from '../models/EditorModels';
import {
  ApplyResult,
  PickedFile,
  RecipeOptions,
  applyProfileWithRecipe,
  decodeLinks,
  ensureDir,
  fetchSubscription,
  isAgeArmored,
  pickProfileFile,
  prepareSubscription,
  proxiesToYaml,
  readTextFile,
  scanQrCode,
  writeProfileFile
} from '../ProfileApi';

const AUTO_TICK_MS: number = 60000;

class StoredProfiles extends ProfilesMetaFile {
  selections: Record<string, Record<string, Object>> = {};
}

class StoredSelections {
  version: number = 1;
  profiles: Record<string, Record<string, Object>> = {};
}

export class ImportOutcome {
  ok: boolean = false;
  message: string = '';
  profileId: string = '';
}

export class ProfilesState extends FeatureState {
  private static instance: ProfilesState | null = null;

  readonly key: string = 'profiles';

  /** Registers the singleton feature on AppStore (idempotent). */
  static ensure(): ProfilesState {
    const store: AppStore = AppStore.get();
    const existing: FeatureState | null = store.getFeature('profiles');
    if (existing instanceof ProfilesState) {
      return existing;
    }
    if (ProfilesState.instance === null) {
      ProfilesState.instance = new ProfilesState();
    }
    store.registerFeature(ProfilesState.instance);
    return ProfilesState.instance;
  }

  private store: AppStore = AppStore.get();
  private host: FeatureHost | null = null;
  private loaded: boolean = false;
  private metas: Map<string, ProfileMeta> = new Map<string, ProfileMeta>();
  private scriptList: ScriptEntry[] = [];
  private iconSetList: IconSet[] = [];
  private updating: Set<string> = new Set<string>();
  private applying: boolean = false;
  private selections: Record<string, Record<string, Object>> = {};
  private autoTimer: number = -1;
  private autoRunning: boolean = false;
  private autoStart: number = -1;
  private foreground: boolean = true;
  /** Selection mirror (kept in profiles_meta.json so it survives AppStore.applyProfile paths). */
  selectedId: string = '';
  order: string[] = [];
  busy: boolean = false;
  message: string = '';

  attach(host: FeatureHost): void {
    this.host = host;
    this.store = AppStore.get();
    this.tryLoad();
  }

  onCoreConnected(): void {
    this.tryLoad();
    this.startAutoTimer();
  }

  onForegroundChanged(active: boolean): void {
    this.foreground = active;
    if (!active) {
      this.stopAutoTimer();
    } else if (this.host !== null && this.store.coreState === 'connected') {
      this.startAutoTimer();
    }
  }

  onCoreDisconnected(): void {
    this.stopAutoTimer();
  }

  private stopAutoTimer(): void {
    if (this.autoStart !== -1) {
      clearTimeout(this.autoStart);
      this.autoStart = -1;
    }
    if (this.autoTimer !== -1) {
      clearInterval(this.autoTimer);
      this.autoTimer = -1;
    }
  }

  dispose(): void {
    this.stopAutoTimer();
    this.foreground = false;
    this.host = null;
    if (ProfilesState.instance === this) {
      ProfilesState.instance = null;
    }
  }

  // ---- persistence ---------------------------------------------------------

  private metaPath(): string {
    return this.store.filesDir + '/profiles_meta.json';
  }

  /** Fast-path selection mirror: only picks, never metas/scripts/icon sets. */
  private selectionPath(): string {
    return this.store.filesDir + '/profiles_selections.json';
  }

  private writeSelections(): boolean {
    if (this.store.filesDir === '') {
      return false;
    }
    const payload = new StoredSelections();
    payload.profiles = this.selections;
    const temp: string = this.selectionPath() + '.' + util.generateRandomUUID(false);
    try {
      if (!writeProfileFile(temp, JSON.stringify(payload))) {
        return false;
      }
      fs.renameSync(temp, this.selectionPath());
      return true;
    } catch (err) {
      return false;
    } finally {
      this.unlinkQuiet(temp);
    }
  }

  private loadSelectionsSidecar(): void {
    const text: string = readTextFile(this.selectionPath());
    if (text === '') {
      return;
    }
    try {
      const parsed = JSON.parse(text) as StoredSelections;
      if (parsed !== null && typeof parsed === 'object' && parsed.profiles !== undefined &&
        parsed.profiles !== null && typeof parsed.profiles === 'object') {
        this.selections = parsed.profiles;
      }
    } catch (err) {
      // Corrupt sidecar: keep selections from profiles_meta.json.
    }
  }

  private clearSelectionsSidecar(): void {
    try {
      const path: string = this.selectionPath();
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (err) {
      // best effort; a later full persist rewrites the canonical meta file
    }
  }

  private tryLoad(): void {
    if (this.loaded || this.store.filesDir === '') {
      return;
    }
    this.loaded = true;
    const text: string = readTextFile(this.metaPath());
    const file: ProfilesMetaFile = new ProfilesMetaFile();
    let selected: string = '';
    let order: string[] = [];
    const items: Record<string, ProfileMetaJson> = {};
    if (text !== '') {
      try {
        const parsed = JSON.parse(text) as StoredProfiles;
        if (parsed !== null && typeof parsed === 'object') {
          if (parsed.selections !== undefined && parsed.selections !== null) {
            this.selections = parsed.selections;
          }
          selected = parsed.selectedId !== undefined ? parsed.selectedId : '';
          order = parsed.order !== undefined && Array.isArray(parsed.order) ? parsed.order : [];
          const rawItems = parsed.items;
          if (rawItems !== undefined && rawItems !== null) {
            const keys: string[] = Object.keys(rawItems);
            for (const key of keys) {
              const meta: ProfileMeta = ProfileMeta.fromJson(rawItems[key]);
              this.metas.set(key, meta);
              const json: ProfileMetaJson = meta.toJson();
              items[key] = json;
            }
          }
          if (Array.isArray(parsed.globalRules)) {
            this.globalRules = parsed.globalRules.filter((line: string) => typeof line === 'string');
          }
          if (parsed.scripts !== undefined && Array.isArray(parsed.scripts)) {
            const rawScripts: ScriptEntryJson[] = parsed.scripts as ScriptEntryJson[];
            for (let i = 0; i < rawScripts.length; i++) {
              const entry: ScriptEntry = ScriptEntry.fromJson(rawScripts[i]);
              if (entry.id !== '') {
                this.scriptList.push(entry);
              }
            }
          }
          if (parsed.iconSets !== undefined && Array.isArray(parsed.iconSets)) {
            const rawSets: IconSetJson[] = parsed.iconSets as IconSetJson[];
            for (let i = 0; i < rawSets.length; i++) {
              const entry: IconSet = IconSet.fromJson(rawSets[i]);
              if (entry.id !== '') {
                this.iconSetList.push(entry);
              }
            }
          }
        }
      } catch (err) {
        // corrupted meta file: start fresh, profiles.json is still intact
      }
    }
    file.selectedId = selected;
    file.order = order;
    file.items = items;
    this.selectedId = selected;
    this.order = order.slice();
    // A fast-path selection write since the last full meta persist wins.
    this.loadSelectionsSidecar();
    this.applyMetaToStore();
  }

  /** Applies stored order / selection / lastUpdate to AppStore's live profile list. */
  private applyMetaToStore(): void {
    if (this.store.profiles.length > 0) {
      const sorted: ProfileItem[] = this.orderedItems();
      this.store.profiles = sorted;
    }
    if (this.selectedId !== '' && this.store.profiles.some((p: ProfileItem) => p.id === this.selectedId)) {
      this.store.selectedProfileId = this.selectedId;
    } else if (this.store.selectedProfileId !== '') {
      this.selectedId = this.store.selectedProfileId;
    }
    for (const item of this.store.profiles) {
      const meta: ProfileMeta | undefined = this.metas.get(item.id);
      if (meta !== undefined) {
        if (meta.lastUpdateMs > item.updatedAt) {
          item.updatedAt = meta.lastUpdateMs;
        }
        if (meta.label !== '') {
          item.name = meta.label;
        }
        if (meta.url !== '') {
          item.url = meta.url;
        }
      }
      item.selected = item.id === this.store.selectedProfileId;
    }
  }

  private persist(): boolean {
    if (this.store.filesDir === '') {
      return false;
    }
    const items: Record<string, ProfileMetaJson> = {};
    this.metas.forEach((meta: ProfileMeta, id: string) => {
      items[id] = meta.toJson();
    });
    const payload: StoredProfiles = new StoredProfiles();
    for (const item of this.store.profiles) {
      const picks = this.selections[item.id];
      if (picks !== undefined) {
        payload.selections[item.id] = picks;
      }
    }
    payload.selectedId = this.selectedId;
    payload.order = this.order;
    payload.items = items;
    const scripts: ScriptEntryJson[] = [];
    for (let i = 0; i < this.scriptList.length; i++) {
      scripts.push(this.scriptList[i].toJson());
    }
    payload.globalRules = this.globalRules;
    payload.scripts = scripts;
    const iconSets: IconSetJson[] = [];
    for (let i = 0; i < this.iconSetList.length; i++) {
      iconSets.push(this.iconSetList[i].toJson());
    }
    payload.iconSets = iconSets;
    const temp: string = this.metaPath() + '.' + util.generateRandomUUID(false);
    try {
      if (!writeProfileFile(temp, JSON.stringify(payload))) {
        return false;
      }
      fs.renameSync(temp, this.metaPath());
      // The full meta now carries the same selections; drop the fast-path copy.
      this.clearSelectionsSidecar();
      return true;
    } catch (err) {
      return false;
    } finally {
      this.unlinkQuiet(temp);
    }
  }

  // ---- reads ---------------------------------------------------------------

  metaOf(id: string): ProfileMeta {
    this.tryLoad();
    const found: ProfileMeta | undefined = this.metas.get(id);
    if (found !== undefined) {
      return found;
    }
    const meta: ProfileMeta = new ProfileMeta();
    this.metas.set(id, meta);
    return meta;
  }

  /** Profiles in display order (stored order first, new ones at the end). */
  orderedItems(): ProfileItem[] {
    const out: ProfileItem[] = [];
    const seen: Set<string> = new Set<string>();
    const byId = new Map<string, ProfileItem>();
    for (const item of this.store.profiles) {
      if (!byId.has(item.id)) {
        byId.set(item.id, item);
      }
    }
    for (const id of this.order) {
      const item = byId.get(id);
      if (item !== undefined && !seen.has(id)) {
        out.push(item);
        seen.add(id);
      }
    }
    for (const item of this.store.profiles) {
      if (!seen.has(item.id)) {
        out.push(item);
      }
    }
    return out;
  }

  isUpdating(id: string): boolean {
    return this.updating.has(id);
  }

  get filesDir(): string {
    return this.store.filesDir;
  }

  /** Last apply error text (AppStore.lastApplyError or a generic fallback). */
  lastError(): string {
    return this.store.lastApplyError !== '' ? this.store.lastApplyError : 'apply failed';
  }

  find(id: string): ProfileItem | undefined {
    return this.store.profiles.find((p: ProfileItem) => p.id === id);
  }

  /** The currently selected profile (null when none). */
  selected(): ProfileItem | null {
    const found: ProfileItem | undefined = this.find(this.store.selectedProfileId);
    return found !== undefined ? found : null;
  }

  private touch(): void {
    this.store.notify();
  }

  /**
   * Selections sent with config.apply: the picks the core reported (an empty
   * map is authoritative after a clear), else the watch state's `now` while no
   * general snapshot is cached yet.
   */
  currentSelection(): Record<string, Object> {
    const selection: Record<string, Object> = {};
    const general = this.store.general;
    if (general !== null) {
      const keys: string[] = Object.keys(general.selections);
      for (const k of keys) {
        selection[k] = general.selections[k];
      }
      return selection;
    }
    for (const g of this.store.proxyState.groups) {
      if (g.now !== undefined && g.now !== '') {
        selection[g.name] = g.now;
      }
    }
    return selection;
  }

  // ---- selection + apply (Recipe path) ------------------------------------

  select(id: string): void {
    if (this.find(id) === undefined) {
      return;
    }
    this.tryLoad();
    this.selectedId = id;
    this.store.selectedProfileId = id;
    for (const p of this.store.profiles) {
      p.selected = p.id === id;
    }
    this.persist();
    this.touch();
  }

  recipeOptionsFor(item: ProfileItem): RecipeOptions {
    const meta: ProfileMeta = this.metaOf(item.id);
    const options: RecipeOptions = new RecipeOptions();
    options.trustInbounds = meta.trustInbounds;
    options.scriptPath = this.resolvedScriptPath(meta);
    options.providersPath = providerDirectory(this.store.filesDir, item.id);
    options.addedRules = meta.useGlobalRules ? this.globalRules.concat(meta.addedRules) : meta.addedRules.slice();
    return options;
  }

  /** Script bound to the profile: library script (`scriptId`) wins over a legacy file path. */
  resolvedScriptPath(meta: ProfileMeta): string {
    if (meta.scriptId !== '') {
      const script: ScriptEntry | null = this.findScript(meta.scriptId);
      if (script !== null && script.path !== '') {
        return script.path;
      }
    }
    return meta.scriptPath;
  }

  private fail(reason: string): boolean {
    this.message = reason;
    this.store.lastApplyError = reason;
    this.touch();
    return false;
  }

  /**
   * Records an accepted proxy.select into the selected profile's persisted
   * selection mirror. VPN-extension startup applies this mirror before any
   * live core state exists, so a pick made on the Proxies page must reach
   * profiles_meta.json immediately. proxy='' drops the group (computed pin
   * clear); an emptied map stays authoritative.
   */
  recordSelection(group: string, proxy: string): void {
    if (group === '') {
      return;
    }
    this.tryLoad();
    const id: string = this.store.selectedProfileId;
    if (id === '' || this.find(id) === undefined) {
      return;
    }
    const current: Record<string, Object> = this.selections[id] ?? {};
    const next: Record<string, Object> = {};
    const keys: string[] = Object.keys(current);
    for (const k of keys) {
      if (k !== group) {
        next[k] = current[k];
      }
    }
    if (proxy !== '') {
      next[group] = proxy;
    }
    this.selections[id] = next;
    this.writeSelections();
  }

  /** Never pass another profile's live picks or fall back to an unpatched whole config. */
  private async applyOnline(item: ProfileItem, startup: boolean = false): Promise<boolean> {
    const previous: string = this.store.selectedProfileId;
    if (!startup && previous !== '') {
      this.selections[previous] = this.currentSelection();
    }
    const picks: Record<string, Object> = this.selections[item.id] ?? {};
    const result: ApplyResult = await applyProfileWithRecipe(item, this.recipeOptionsFor(item), picks);
    if (!result.ok) {
      return this.fail(result.error || 'apply failed');
    }
    this.store.lastApplyError = '';
    return true;
  }

  private async refreshAfterApply(): Promise<void> {
    try {
      await this.store.refreshAll();
    } catch (err) {
      // config.apply already committed. A failed UI read is not an apply failure.
    }
    this.touch();
  }

  async applyProfile(id: string): Promise<boolean> {
    this.tryLoad();
    const item: ProfileItem | undefined = this.find(id);
    if (item === undefined || this.applying) {
      return this.fail('Profile unavailable or busy');
    }
    if (!this.store.core.isConnected()) {
      this.select(id);
      return false;
    }
    this.applying = true;
    try {
      const decryptError: string = await this.ensureDecrypted(item);
      if (decryptError !== '') {
        return this.fail(decryptError);
      }
      if (this.find(id) !== item || !await this.applyOnline(item)) {
        return false;
      }
      this.select(id);
      await this.refreshAfterApply();
      return true;
    } catch (err) {
      return this.fail(err instanceof Error ? err.message : 'apply failed');
    } finally {
      this.applying = false;
    }
  }

  async applySelectedForCore(): Promise<boolean> {
    this.tryLoad();
    const item: ProfileItem | null = this.selected();
    if (item === null || !this.store.core.isConnected()) {
      return false;
    }
    const decryptError: string = await this.ensureDecrypted(item);
    if (decryptError !== '') {
      return this.fail(decryptError);
    }
    return await this.applyOnline(item, true);
  }

  /** Re-applies the currently selected profile (used after edits keep it current). */
  async reapplyIfSelected(id: string): Promise<boolean> {
    if (this.store.selectedProfileId === id && this.store.core.isConnected()) {
      return await this.applyProfile(id);
    }
    // Inactive or offline edits take effect at the next apply.
    return true;
  }

  // ---- import --------------------------------------------------------------

  private nextName(base: string): string {
    let name: string = base;
    let n: number = 2;
    while (this.store.profiles.some((p: ProfileItem) => p.name === name)) {
      name = base + ' ' + n.toString();
      n++;
    }
    return name;
  }

  private addProfile(name: string, content: string, type: string, url: string,
    userinfo: SubscriptionInfo | null): ProfileItem {
    const item: ProfileItem = this.store.addProfileFromContent(name, content, type, url);
    const meta: ProfileMeta = new ProfileMeta();
    meta.subscriptionInfo = userinfo;
    meta.lastUpdateMs = Date.now();
    this.metas.set(item.id, meta);
    if (this.order.indexOf(item.id) < 0) {
      this.order.push(item.id);
    }
    item.updatedAt = meta.lastUpdateMs;
    this.persist();
    this.touch();
    return item;
  }

  /** Imports one subscription URL (http 200 + body). */
  async importFromUrl(url: string, label: string = '', ageKey: string = ''): Promise<ImportOutcome> {
    const outcome: ImportOutcome = new ImportOutcome();
    const trimmed: string = url.trim();
    if (!isHttpUrl(trimmed)) {
      outcome.message = 'Invalid URL';
      return outcome;
    }
    if (this.store.profiles.some((p: ProfileItem) => p.url === trimmed && trimmed !== '')) {
      outcome.message = 'Already exists';
      return outcome;
    }
    const fetched = await fetchSubscription(trimmed);
    if (!fetched.ok) {
      outcome.message = fetched.error !== '' ? fetched.error : 'download failed';
      return outcome;
    }
    const key: string = ageKey.trim();
    const temp: string = this.store.filesDir + '/' + util.generateRandomUUID(false) + '.yaml';
    try {
      // The edit page is the only key input. Keep a new locked import pending until then.
      const locked: boolean = isAgeArmored(fetched.content.trimStart()) && key === '';
      const text: string = locked ? fetched.content.trimStart() :
        await prepareSubscription(temp, fetched.content, key);
      if (this.store.profiles.some((p: ProfileItem) => p.url === trimmed)) {
        throw new Error('Already exists');
      }
      const base: string = label.trim() !== '' ? label.trim()
        : (fetched.filename !== '' ? fetched.filename : defaultLabelForUrl(trimmed));
      const item: ProfileItem = this.addProfile(this.nextName(base), text, 'url', trimmed, fetched.userinfo);
      this.metaOf(item.id).ageSecretKey = key;
      if (readTextFile(item.path) !== text || !this.persist()) {
        this.removeProfile(item.id);
        throw new Error('write failed');
      }
      outcome.ok = true;
      outcome.profileId = item.id;
      outcome.message = locked ? Strings.t(K.ageSecretKeyRequiredTip) : item.name;
    } catch (err) {
      outcome.message = err instanceof Error ? err.message : 'Invalid subscription';
    } finally {
      this.unlinkQuiet(temp);
    }
    return outcome;
  }

  /** Imports pasted profile content (YAML / JSON). */
  importFromContent(content: string, label: string = '', type: string = 'file'): ImportOutcome {
    const outcome: ImportOutcome = new ImportOutcome();
    const text: string = content.trim();
    if (text === '') {
      outcome.message = 'Empty content';
      return outcome;
    }
    const name: string = this.nextName(label.trim() !== '' ? label.trim() : 'Local profile');
    const item: ProfileItem = this.addProfile(name, text, type, '', null);
    outcome.ok = true;
    outcome.profileId = item.id;
    outcome.message = name;
    return outcome;
  }

  /** Imports a batch of pasted lines: share links → one profile; http URLs → subscriptions. */
  async importFromText(text: string, label: string = ''): Promise<ImportOutcome> {
    const lines: string[] = [];
    for (const raw of text.split('\n')) {
      const line: string = raw.trim();
      if (line !== '') {
        lines.push(line);
      }
    }
    if (lines.length === 0) {
      const empty: ImportOutcome = new ImportOutcome();
      empty.message = 'Empty input';
      return empty;
    }
    const shareLines: string[] = [];
    const urlLines: string[] = [];
    for (const line of lines) {
      if (isShareLink(line)) {
        shareLines.push(line);
      } else if (isHttpUrl(line)) {
        urlLines.push(line);
      }
    }
    // A single non-link line that looks like a YAML config is an inline profile.
    if (shareLines.length === 0 && urlLines.length === 0) {
      if (lines.length === 1 || (lines.length === 2 && lines[0].startsWith('#'))) {
        return this.importFromContent(text, label, 'file');
      }
      return this.importFromContent(text, label, 'file');
    }
    let imported: number = 0;
    let firstId: string = '';
    let lastError: string = '';
    if (shareLines.length > 0) {
      try {
        const decoded: Object[][] = await decodeLinks(shareLines, this.store.filesDir);
        const proxies: Object[] = [];
        for (const group of decoded) {
          for (const proxy of group) {
            proxies.push(proxy);
          }
        }
        const yaml: string = proxiesToYaml(proxies);
        if (yaml !== '') {
          const oc: ImportOutcome = this.importFromContent(yaml, label.trim() !== '' ? label.trim() : 'Share links', 'file');
          if (oc.ok) {
            imported++;
            firstId = oc.profileId;
          }
        } else {
          lastError = 'decode failed';
        }
      } catch (err) {
        lastError = err instanceof Error ? err.message : 'decode failed';
      }
    }
    for (const url of urlLines) {
      const oc: ImportOutcome = await this.importFromUrl(url, urlLines.length === 1 ? label : '');
      if (oc.ok) {
        imported++;
        if (firstId === '') {
          firstId = oc.profileId;
        }
      } else if (lastError === '') {
        lastError = oc.message;
      }
    }
    const out: ImportOutcome = new ImportOutcome();
    out.ok = imported > 0;
    out.profileId = firstId;
    out.message = out.ok ? ('imported ' + imported.toString()) : (lastError !== '' ? lastError : 'import failed');
    this.message = out.message;
    return out;
  }

  /** Imports from the document picker (file chosen by the user). */
  async importFromFile(context: common.Context): Promise<ImportOutcome> {
    let picked: PickedFile | null = null;
    try {
      picked = await pickProfileFile(context);
    } catch (err) {
      const failure = new ImportOutcome();
      failure.message = err instanceof Error ? err.message : 'Unable to read file';
      return failure;
    }
    if (picked === null) {
      const cancelled: ImportOutcome = new ImportOutcome();
      cancelled.message = 'cancelled';
      return cancelled;
    }
    const name: string = picked.name.replace(new RegExp('\\.(ya?ml|txt|conf|json)$', 'i'), '');
    return this.importFromContent(picked.content, name !== '' ? name : 'Local profile', 'file');
  }

  /** QR scan → URL / share link / inline YAML. */
  async importFromQr(context: common.Context): Promise<ImportOutcome> {
    const text: string = await scanQrCode(context);
    if (text === '') {
      const cancelled: ImportOutcome = new ImportOutcome();
      cancelled.message = 'cancelled';
      return cancelled;
    }
    return this.importFromText(text, '');
  }

  // ---- custom profile content (D-1) -----------------------------------------

  /** Reads the profile file text ('' when missing). */
  readProfileText(id: string): string {
    const item: ProfileItem | undefined = this.find(id);
    if (item === undefined) {
      return '';
    }
    return readTextFile(item.path);
  }

  /**
   * Writes new YAML back into an existing profile (custom-profile edit): same
   * path, updated name (meta.label) + updatedAt, re-applied when selected.
   */
  writeProfileContent(id: string, name: string, content: string): boolean {
    const item: ProfileItem | undefined = this.find(id);
    if (item === undefined) {
      return false;
    }
    if (!writeProfileFile(item.path, content)) {
      return false;
    }
    const label: string = name.trim();
    if (label !== '') {
      item.name = label;
      this.metaOf(id).label = label;
    }
    item.updatedAt = Date.now();
    this.persist();
    this.touch();
    this.reapplyIfSelected(id).catch(() => {
      // apply errors land in AppStore.lastApplyError
    });
    return true;
  }

  /** Creates exactly one new custom profile from the builder's YAML. */
  createCustomProfile(name: string, content: string): string {
    const trimmed: string = name.trim();
    const unique: string = this.nextName(trimmed !== '' ? trimmed : 'Custom');
    const item: ProfileItem = this.addProfile(unique, content, 'custom', '', null);
    this.metaOf(item.id).autoUpdate = false;
    this.persist();
    this.touch();
    return item.id;
  }

  // ---- age-encrypted profiles (Gap 11) --------------------------------------

  /**
   * FlClash `controller.validateProfile`: an age-encrypted profile file is
   * rewritten in place with its plaintext (`config.decrypt`) before it is
   * validated / applied. Returns '' on success (or when nothing to do), else
   * the error text.
   */
  async ensureDecrypted(item: ProfileItem): Promise<string> {
    const text: string = readTextFile(item.path);
    if (!isAgeArmored(text)) {
      return '';
    }
    const key: string = this.metaOf(item.id).ageSecretKey.trim();
    if (key === '') {
      return Strings.t(K.ageSecretKeyRequiredTip);
    }
    const temp: string = item.path + '.' + util.generateRandomUUID(false) + '.yaml';
    try {
      await prepareSubscription(temp, text, key);
      if (this.find(item.id) !== item || readTextFile(item.path) !== text) {
        return 'Profile changed';
      }
      fs.renameSync(temp, item.path);
      return '';
    } catch (err) {
      return err instanceof Error ? err.message : 'decrypt failed';
    } finally {
      this.unlinkQuiet(temp);
    }
  }

  setAgeSecretKey(id: string, key: string): void {
    this.metaOf(id).ageSecretKey = key.trim();
    this.persist();
    this.touch();
  }

  // ---- update (re-fetch subscription + userinfo) ---------------------------

  private async refreshOne(id: string): Promise<boolean> {
    const item: ProfileItem | undefined = this.find(id);
    if (item === undefined || item.type !== 'url' || item.url === undefined || item.url === '') {
      return this.fail('Missing subscription URL');
    }
    if (this.updating.has(id)) {
      return this.fail('Update already running');
    }
    const url: string = item.url;
    this.updating.add(id);
    this.touch();
    const stamp: number = item.updatedAt;
    const meta: ProfileMeta = this.metaOf(id);
    const key: string = meta.ageSecretKey.trim();
    const temp: string = item.path + '.' + util.generateRandomUUID(false) + '.yaml';
    const backup: string = temp + '.bak';
    let replaced: boolean = false;
    let locked: boolean = false;
    try {
      const fetched = await fetchSubscription(url);
      if (!fetched.ok) {
        return this.fail(fetched.error || 'download failed');
      }
      if (isAgeArmored(fetched.content.trimStart()) && key === '') {
        return this.fail(Strings.t(K.ageSecretKeyRequiredTip));
      }
      await prepareSubscription(temp, fetched.content, key);
      if (this.find(id) !== item || item.url !== url || item.updatedAt !== stamp ||
        key !== meta.ageSecretKey.trim() || this.applying) {
        return this.fail('Profile changed or busy');
      }
      const active: boolean = this.store.selectedProfileId === id && this.store.core.isConnected();
      if (active) {
        this.applying = true;
        locked = true;
      }
      // Keep a rollback copy while applying the stable path (the core retains the source).
      const existed: boolean = fs.accessSync(item.path);
      if (existed) {
        fs.copyFileSync(item.path, backup);
      }
      fs.renameSync(temp, item.path);
      replaced = true;
      const previousTime: number = meta.lastUpdateMs;
      const previousInfo: SubscriptionInfo | null = meta.subscriptionInfo;
      let applied: boolean = false;
      try {
        if (active) {
          if (!await this.applyOnline(item)) {
            throw new Error(this.lastError());
          }
          applied = true;
        }
        if (this.find(id) !== item || item.url !== url || key !== meta.ageSecretKey.trim()) {
          throw new Error('Profile changed');
        }
        item.updatedAt = Date.now();
        meta.lastUpdateMs = item.updatedAt;
        meta.subscriptionInfo = fetched.userinfo;
        if (!this.persist()) {
          throw new Error('Metadata write failed');
        }
      } catch (err) {
        item.updatedAt = stamp;
        meta.lastUpdateMs = previousTime;
        meta.subscriptionInfo = previousInfo;
        if (this.find(id) === item) {
          if (existed) {
            fs.renameSync(backup, item.path);
          } else {
            fs.unlinkSync(item.path);
          }
          if (applied && (!existed || !await this.applyOnline(item))) {
            throw new Error('Failed to restore running profile');
          }
        }
        replaced = false;
        throw err instanceof Error ? err : new Error(String(err));
      }
      replaced = false;
      this.message = '';
      if (active) {
        await this.refreshAfterApply();
      }
      return true;
    } catch (err) {
      return this.fail(err instanceof Error ? err.message : 'update failed');
    } finally {
      if (locked) {
        this.applying = false;
      }
      this.unlinkQuiet(temp);
      // Retain the backup if the filesystem itself refused rollback.
      if (!replaced) {
        this.unlinkQuiet(backup);
      }
      this.updating.delete(id);
      this.touch();
    }
  }

  async updateProfile(id: string): Promise<boolean> {
    return await this.refreshOne(id);
  }

  /** "Update all profiles" (FlClash `updateProfiles`): every url profile, sequentially. */
  async updateAll(): Promise<number> {
    if (this.busy) {
      return 0;
    }
    this.busy = true;
    this.touch();
    let okCount: number = 0;
    let failCount: number = 0;
    try {
      for (const item of this.orderedItems()) {
        if (item.type === 'url') {
          const ok: boolean = await this.refreshOne(item.id);
          if (ok) {
            okCount++;
          } else {
            failCount++;
          }
        }
      }
    } finally {
      this.busy = false;
    }
    this.message = failCount === 0 ? ('updated ' + okCount.toString()) : ('failed ' + failCount.toString());
    this.touch();
    return okCount;
  }

  // ---- edit / delete / reorder --------------------------------------------

  renameProfile(id: string, label: string): void {
    const item: ProfileItem | undefined = this.find(id);
    const trimmed: string = label.trim();
    if (item === undefined || trimmed === '') {
      return;
    }
    item.name = trimmed;
    // AppStore owns profiles.json and exposes no rename; the override is kept in
    // profiles_meta.json (ProfileMeta.label) and re-applied on load.
    this.metaOf(id).label = trimmed;
    this.persist();
    this.touch();
  }

  setUrl(id: string, url: string): void {
    const item: ProfileItem | undefined = this.find(id);
    if (item === undefined) {
      return;
    }
    item.url = url.trim();
    this.metaOf(id).url = url.trim();
    this.persist();
    this.touch();
  }

  setTrustInbounds(id: string, trust: boolean): void {
    this.metaOf(id).trustInbounds = trust;
    this.persist();
    this.touch();
  }

  setScriptPath(id: string, path: string): void {
    this.metaOf(id).scriptPath = path;
    if (path !== '') {
      this.metaOf(id).scriptId = '';
    }
    this.persist();
    this.touch();
  }

  /** Binds a script-library script to a profile ('' = none). */
  setScriptId(id: string, scriptId: string): void {
    const meta: ProfileMeta = this.metaOf(id);
    meta.scriptId = scriptId;
    if (scriptId !== '') {
      meta.scriptPath = '';
    }
    this.persist();
    this.touch();
  }

  setProvidersPath(id: string, path: string): void {
    this.metaOf(id).providersPath = path;
    this.persist();
    this.touch();
  }

  // ---- added rules + filters (edited via rule_form / filter_form) ----------

  /** Raw added-rule strings of a profile (copy; fed to the rule form via RuleDef.parse). */
  globalRules: string[] = [];

  updateGlobalRules(id: string, enabled: boolean, rules: string[]): void {
    this.globalRules = rules.slice();
    this.metaOf(id).useGlobalRules = enabled;
    this.persist();
    this.touch();
  }

  addedRulesOf(id: string): string[] {
    this.tryLoad();
    return this.metaOf(id).addedRules.slice();
  }

  setAddedRules(id: string, rawRules: string[]): void {
    const out: string[] = [];
    for (let i = 0; i < rawRules.length; i++) {
      const raw: string = rawRules[i].trim();
      if (raw !== '') {
        out.push(raw);
      }
    }
    this.metaOf(id).addedRules = out;
    this.persist();
    this.touch();
  }

  /** Request filters of a profile as FilterDef copies for FilterFormSession. */
  filtersOf(id: string): FilterDef[] {
    this.tryLoad();
    const stored: FilterDefJson[] = this.metaOf(id).filters;
    const out: FilterDef[] = [];
    for (let i = 0; i < stored.length; i++) {
      const f: FilterDefJson = stored[i];
      out.push(new FilterDef(f.label !== undefined ? f.label : '', f.regex !== undefined ? f.regex : ''));
    }
    return out;
  }

  setFilters(id: string, filters: FilterDef[]): void {
    const out: FilterDefJson[] = [];
    for (let i = 0; i < filters.length; i++) {
      const entry: FilterDefJson = {
        label: filters[i].label.trim(),
        regex: filters[i].regex.trim()
      };
      out.push(entry);
    }
    this.metaOf(id).filters = out;
    this.persist();
    this.touch();
  }

  setAutoUpdate(id: string, enabled: boolean, intervalMinutes: number = -1): void {
    const meta: ProfileMeta = this.metaOf(id);
    meta.autoUpdate = enabled;
    if (intervalMinutes > 0) {
      meta.autoUpdateIntervalMinutes = Math.floor(intervalMinutes);
    }
    this.persist();
    this.touch();
  }

  removeProfile(id: string): void {
    if (this.find(id) === undefined) {
      return;
    }
    this.store.deleteProfile(id);
    this.metas.delete(id);
    this.selections[id] = {};
    const idx: number = this.order.indexOf(id);
    if (idx >= 0) {
      this.order.splice(idx, 1);
    }
    if (this.selectedId === id) {
      this.selectedId = '';
    }
    this.persist();
    this.touch();
  }

  reorder(ids: string[]): void {
    const next: string[] = [];
    for (const id of ids) {
      if (next.indexOf(id) < 0) {
        next.push(id);
      }
    }
    for (const item of this.store.profiles) {
      if (next.indexOf(item.id) < 0) {
        next.push(item.id);
      }
    }
    this.order = next;
    this.store.profiles = this.orderedItems();
    this.persist();
    this.touch();
  }

  moveProfile(id: string, delta: number): void {
    const ids: string[] = this.orderedItems().map((p: ProfileItem) => p.id);
    const idx: number = ids.indexOf(id);
    const target: number = idx + delta;
    if (idx < 0 || target < 0 || target >= ids.length) {
      return;
    }
    const moved: string = ids[idx];
    ids[idx] = ids[target];
    ids[target] = moved;
    this.reorder(ids);
  }

  // ---- script library (T6 — FlClash `views/config/scripts.dart`) -----------

  get scripts(): ScriptEntry[] {
    this.tryLoad();
    return this.scriptList;
  }

  findScript(id: string): ScriptEntry | null {
    this.tryLoad();
    for (let i = 0; i < this.scriptList.length; i++) {
      if (this.scriptList[i].id === id) {
        return this.scriptList[i];
      }
    }
    return null;
  }

  private uniqueScriptName(base: string): string {
    let name: string = base;
    let n: number = 2;
    while (this.scriptList.some((s: ScriptEntry) => s.name === name)) {
      name = base + ' ' + n.toString();
      n++;
    }
    return name;
  }

  private scriptFilePath(id: string): string {
    const dir: string = this.store.filesDir + '/scripts';
    if (!ensureDir(dir)) {
      return '';
    }
    return dir + '/' + id + '.js';
  }

  scriptContent(id: string): string {
    const script: ScriptEntry | null = this.findScript(id);
    if (script === null || script.path === '') {
      return '';
    }
    return readTextFile(script.path);
  }

  /** Adds a script to the library and writes its file. */
  addScript(name: string, content: string, url: string = ''): ScriptEntry | null {
    this.tryLoad();
    if (this.store.filesDir === '') {
      return null;
    }
    const id: string = util.generateRandomUUID(false);
    const path: string = this.scriptFilePath(id);
    if (path === '' || !writeProfileFile(path, content)) {
      return null;
    }
    const entry: ScriptEntry = new ScriptEntry();
    entry.id = id;
    const base: string = name.trim() !== '' ? name.trim() : 'Script';
    entry.name = this.uniqueScriptName(base);
    entry.url = url.trim();
    entry.path = path;
    entry.lastUpdateMs = Date.now();
    this.scriptList.push(entry);
    this.persist();
    this.touch();
    return entry;
  }

  updateScriptContent(id: string, content: string): boolean {
    const script: ScriptEntry | null = this.findScript(id);
    if (script === null) {
      return false;
    }
    if (script.path === '') {
      script.path = this.scriptFilePath(id);
    }
    if (script.path === '' || !writeProfileFile(script.path, content)) {
      return false;
    }
    script.lastUpdateMs = Date.now();
    this.persist();
    this.touch();
    return true;
  }

  renameScript(id: string, name: string): void {
    const script: ScriptEntry | null = this.findScript(id);
    const trimmed: string = name.trim();
    if (script === null || trimmed === '') {
      return;
    }
    script.name = trimmed;
    this.persist();
    this.touch();
  }

  setScriptUrl(id: string, url: string): void {
    const script: ScriptEntry | null = this.findScript(id);
    if (script === null) {
      return;
    }
    script.url = url.trim();
    this.persist();
    this.touch();
  }

  /** Re-downloads a remote script into its cached file. */
  async syncScript(id: string): Promise<boolean> {
    const script: ScriptEntry | null = this.findScript(id);
    if (script === null || script.url === '') {
      return false;
    }
    const fetched = await fetchSubscription(script.url);
    if (!fetched.ok) {
      this.message = fetched.error !== '' ? fetched.error : 'download failed';
      this.touch();
      return false;
    }
    if (script.path === '') {
      script.path = this.scriptFilePath(id);
    }
    if (script.path === '' || !writeProfileFile(script.path, fetched.content)) {
      this.message = 'write failed';
      this.touch();
      return false;
    }
    script.lastUpdateMs = Date.now();
    this.persist();
    this.touch();
    return true;
  }

  private unlinkQuiet(path: string): void {
    if (path === '') {
      return;
    }
    try {
      fs.unlinkSync(path);
    } catch (err) {
      // already gone
    }
  }

  removeScript(id: string): void {
    let idx: number = -1;
    for (let i = 0; i < this.scriptList.length; i++) {
      if (this.scriptList[i].id === id) {
        idx = i;
        break;
      }
    }
    if (idx < 0) {
      return;
    }
    const removed: ScriptEntry = this.scriptList[idx];
    this.scriptList.splice(idx, 1);
    this.metas.forEach((meta: ProfileMeta) => {
      if (meta.scriptId === id) {
        meta.scriptId = '';
      }
    });
    this.unlinkQuiet(removed.path);
    this.persist();
    this.touch();
  }

  moveScript(id: string, delta: number): void {
    let idx: number = -1;
    for (let i = 0; i < this.scriptList.length; i++) {
      if (this.scriptList[i].id === id) {
        idx = i;
        break;
      }
    }
    const target: number = idx + delta;
    if (idx < 0 || target < 0 || target >= this.scriptList.length) {
      return;
    }
    const moved: ScriptEntry = this.scriptList[idx];
    this.scriptList[idx] = this.scriptList[target];
    this.scriptList[target] = moved;
    this.persist();
    this.touch();
  }

  // ---- icon sets (T4 — FlClash `views/config/icon_sets.dart`) --------------

  get iconSets(): IconSet[] {
    this.tryLoad();
    return this.iconSetList;
  }

  findIconSet(id: string): IconSet | null {
    this.tryLoad();
    for (let i = 0; i < this.iconSetList.length; i++) {
      if (this.iconSetList[i].id === id) {
        return this.iconSetList[i];
      }
    }
    return null;
  }

  private uniqueIconSetName(base: string): string {
    let name: string = base;
    let n: number = 2;
    while (this.iconSetList.some((s: IconSet) => s.name === name)) {
      name = base + ' ' + n.toString();
      n++;
    }
    return name;
  }

  /**
   * Adds (or updates, when the URL matches) an icon set from gallery JSON.
   * Returns the id, or '' when the content is not a valid icon set.
   */
  addIconSet(name: string, content: string, url: string = ''): string {
    this.tryLoad();
    const parsed: IconSet | null = parseIconSet(content);
    if (parsed === null) {
      return '';
    }
    const trimmedUrl: string = url.trim();
    if (trimmedUrl !== '') {
      for (let i = 0; i < this.iconSetList.length; i++) {
        const existing: IconSet = this.iconSetList[i];
        if (existing.url === trimmedUrl) {
          existing.icons = parsed.icons;
          existing.lastUpdateMs = Date.now();
          if (name.trim() !== '') {
            existing.name = name.trim();
          } else if (existing.name === '' && parsed.name !== '') {
            existing.name = parsed.name;
          }
          this.persist();
          this.touch();
          return existing.id;
        }
      }
    }
    const id: string = util.generateRandomUUID(false);
    const base: string = name.trim() !== '' ? name.trim() : (parsed.name !== '' ? parsed.name : 'Icon set');
    parsed.id = id;
    parsed.name = this.uniqueIconSetName(base);
    parsed.url = trimmedUrl;
    parsed.lastUpdateMs = Date.now();
    this.iconSetList.push(parsed);
    this.persist();
    this.touch();
    return id;
  }

  /** Downloads + parses an icon gallery URL. '' on failure (see `message`). */
  async importIconSetFromUrl(url: string, name: string = ''): Promise<string> {
    const trimmed: string = url.trim();
    if (!isHttpUrl(trimmed)) {
      this.message = 'Invalid URL';
      return '';
    }
    const fetched = await fetchSubscription(trimmed);
    if (!fetched.ok) {
      this.message = fetched.error !== '' ? fetched.error : 'download failed';
      return '';
    }
    const id: string = this.addIconSet(name, fetched.content, trimmed);
    if (id === '') {
      this.message = Strings.t(K.invalidIconSet);
    }
    return id;
  }

  async syncIconSet(id: string): Promise<boolean> {
    const set: IconSet | null = this.findIconSet(id);
    if (set === null || set.url === '') {
      return false;
    }
    const fetched = await fetchSubscription(set.url);
    if (!fetched.ok) {
      this.message = fetched.error !== '' ? fetched.error : 'download failed';
      this.touch();
      return false;
    }
    const parsed: IconSet | null = parseIconSet(fetched.content);
    if (parsed === null) {
      this.message = Strings.t(K.invalidIconSet);
      this.touch();
      return false;
    }
    set.icons = parsed.icons;
    set.lastUpdateMs = Date.now();
    this.persist();
    this.touch();
    return true;
  }

  renameIconSet(id: string, name: string): void {
    const set: IconSet | null = this.findIconSet(id);
    const trimmed: string = name.trim();
    if (set === null || trimmed === '') {
      return;
    }
    set.name = trimmed;
    this.persist();
    this.touch();
  }

  removeIconSet(id: string): void {
    for (let i = 0; i < this.iconSetList.length; i++) {
      if (this.iconSetList[i].id === id) {
        this.iconSetList.splice(i, 1);
        this.persist();
        this.touch();
        return;
      }
    }
  }

  // ---- auto-update scheduler (foreground only) -----------------------------

  private startAutoTimer(): void {
    // The extension loads metadata and applies the selection, but only the UI updates subscriptions.
    if (this.store.role === 'extension' || !this.foreground || this.autoTimer !== -1) {
      return;
    }
    this.autoStart = setTimeout(() => {
      this.autoStart = -1;
      this.autoTick().catch(() => {
        // retried next tick
      });
    }, 3000);
    this.autoTimer = setInterval(() => {
      this.autoTick().catch(() => {
        // retried next tick
      });
    }, AUTO_TICK_MS);
  }

  /** True when the profile is a remote subscription that is due for auto-update. */
  isDue(item: ProfileItem, now: number): boolean {
    if (item.type !== 'url' || item.url === undefined || item.url === '') {
      return false;
    }
    const meta: ProfileMeta = this.metaOf(item.id);
    if (!meta.autoUpdate) {
      return false;
    }
    const minutes: number = meta.autoUpdateIntervalMinutes > 0 ? meta.autoUpdateIntervalMinutes
      : DEFAULT_AUTO_UPDATE_MINUTES;
    let last: number = meta.lastUpdateMs > 0 ? meta.lastUpdateMs : item.updatedAt;
    if (last <= 0) {
      return false;
    }
    return now - last >= minutes * 60000;
  }

  /** Checks every profile for a due auto-update and refreshes them one by one. */
  async autoTick(): Promise<void> {
    if (this.store.role === 'extension' || !this.foreground || this.autoRunning || this.store.filesDir === '') {
      return;
    }
    this.tryLoad();
    const now: number = Date.now();
    const due: string[] = [];
    for (const item of this.orderedItems()) {
      if (this.isDue(item, now)) {
        due.push(item.id);
      }
    }
    if (due.length === 0) {
      return;
    }
    this.autoRunning = true;
    try {
      for (const id of due) {
        if (!this.foreground || (this.host !== null && this.autoTimer === -1)) {
          break;
        }
        await this.refreshOne(id);
      }
    } finally {
      this.autoRunning = false;
    }
  }
}
