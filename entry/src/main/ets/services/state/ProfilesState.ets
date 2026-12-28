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
import { AppStore } from '../AppStore';
import { FeatureHost, FeatureState } from './FeatureState';
import { ProfileItem } from '../Models';
import {
  DEFAULT_AUTO_UPDATE_MINUTES,
  ProfileMeta,
  ProfileMetaJson,
  ProfilesMetaFile,
  SubscriptionInfo,
  defaultLabelForUrl,
  isHttpUrl,
  isShareLink
} from '../models/ProfileModels';
import {
  ApplyResult,
  PickedFile,
  RecipeOptions,
  applyProfileWithRecipe,
  decodeLinks,
  fetchSubscription,
  pickProfileFile,
  proxiesToYaml,
  readClipboardText,
  readTextFile,
  scanQrCode,
  writeProfileFile
} from '../ProfileApi';

const AUTO_TICK_MS: number = 60000;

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
  private updating: Set<string> = new Set<string>();
  private autoTimer: number = -1;
  private autoRunning: boolean = false;
  private firstAutoCheckDone: boolean = false;
  /** Selection mirror (kept in profiles_meta.json so it survives AppStore.applyProfile paths). */
  selectedId: string = '';
  order: string[] = [];
  busy: boolean = false;
  message: string = '';

  attach(host: FeatureHost): void {
    this.host = host;
    this.store = AppStore.get();
    this.tryLoad();
    this.startAutoTimer();
  }

  onCoreConnected(): void {
    this.tryLoad();
    if (!this.firstAutoCheckDone) {
      this.firstAutoCheckDone = true;
      setTimeout(() => {
        this.autoTick().catch(() => {
          // next tick retries
        });
      }, 3000);
    }
  }

  dispose(): void {
    if (this.autoTimer !== -1) {
      clearInterval(this.autoTimer);
      this.autoTimer = -1;
    }
  }

  // ---- persistence ---------------------------------------------------------

  private metaPath(): string {
    return this.store.filesDir + '/profiles_meta.json';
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
        const parsed = JSON.parse(text) as ProfilesMetaFile;
        if (parsed !== null && typeof parsed === 'object') {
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

  private persist(): void {
    if (this.store.filesDir === '') {
      return;
    }
    const items: Record<string, ProfileMetaJson> = {};
    this.metas.forEach((meta: ProfileMeta, id: string) => {
      items[id] = meta.toJson();
    });
    const payload: ProfilesMetaFile = {
      selectedId: this.selectedId,
      order: this.order,
      items: items
    };
    writeProfileFile(this.metaPath(), JSON.stringify(payload));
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
    for (const id of this.order) {
      for (const item of this.store.profiles) {
        if (item.id === id && !seen.has(id)) {
          out.push(item);
          seen.add(id);
        }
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

  private currentSelection(): Record<string, Object> {
    const selection: Record<string, Object> = {};
    const general = this.store.general;
    if (general !== null) {
      const keys: string[] = Object.keys(general.selections);
      for (const k of keys) {
        selection[k] = general.selections[k];
      }
      if (keys.length > 0) {
        return selection;
      }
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
    options.scriptPath = meta.scriptPath;
    options.providersPath = meta.providersPath;
    return options;
  }

  /**
   * Selects the profile and applies it: `config.apply source.compose` with the profile's
   * Recipe (source + script/providers + override/host patch). Falls back to the whole
   * apply (`AppStore.applyProfile`) only when the core answers `unsupported`.
   */
  async applyProfile(id: string): Promise<boolean> {
    const item: ProfileItem | undefined = this.find(id);
    if (item === undefined) {
      return false;
    }
    this.select(id);
    if (!this.store.core.isConnected()) {
      return false;
    }
    const options: RecipeOptions = this.recipeOptionsFor(item);
    const result: ApplyResult = await applyProfileWithRecipe(item, options, this.currentSelection());
    if (result.ok) {
      this.store.lastApplyError = '';
      await this.store.refreshAll();
      this.touch();
      return true;
    }
    if (result.kind === 'unsupported') {
      return await this.store.applyProfile(id);
    }
    this.store.lastApplyError = result.error;
    this.touch();
    return false;
  }

  /**
   * Extension-process / VPN-start path (mirror of AppStore.applySelectedForCore but
   * through the Recipe): applies the persisted selected profile via compose.
   */
  async applySelectedForCore(): Promise<boolean> {
    this.tryLoad();
    const item: ProfileItem | null = this.selected();
    if (item === null || !this.store.core.isConnected()) {
      return false;
    }
    try {
      const general = await this.store.core.general();
      if (general !== null) {
        this.store.general = general;
      }
    } catch (err) {
      // selection falls back to the watch state
    }
    const result: ApplyResult = await applyProfileWithRecipe(item, this.recipeOptionsFor(item), this.currentSelection());
    if (result.ok) {
      this.store.lastApplyError = '';
      return true;
    }
    if (result.kind === 'unsupported') {
      return await this.store.applySelectedForCore();
    }
    this.store.lastApplyError = result.error;
    return false;
  }

  /** Re-applies the currently selected profile (used after edits keep it current). */
  async reapplyIfSelected(id: string): Promise<void> {
    if (this.store.selectedProfileId === id && this.store.core.isConnected()) {
      await this.applyProfile(id);
    }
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
  async importFromUrl(url: string, label: string = ''): Promise<ImportOutcome> {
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
    const base: string = label.trim() !== '' ? label.trim()
      : (fetched.filename !== '' ? fetched.filename : defaultLabelForUrl(trimmed));
    const name: string = this.nextName(base);
    const item: ProfileItem = this.addProfile(name, fetched.content, 'url', trimmed, fetched.userinfo);
    outcome.ok = true;
    outcome.profileId = item.id;
    outcome.message = name;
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
        const decoded: Object[][] = await decodeLinks(shareLines);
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
    const picked: PickedFile | null = await pickProfileFile(context);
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

  /** Clipboard text → URL / share link / inline YAML. */
  async importFromClipboard(): Promise<ImportOutcome> {
    const text: string = await readClipboardText();
    if (text.trim() === '') {
      const empty: ImportOutcome = new ImportOutcome();
      empty.message = 'Clipboard is empty';
      return empty;
    }
    return this.importFromText(text, '');
  }

  /** Custom profile: creates the record; WS3b's custom_profile editor edits its content. */
  addCustomProfile(label: string): string {
    const name: string = this.nextName(label.trim() !== '' ? label.trim() : 'Custom');
    const item: ProfileItem = this.addProfile(name, 'proxies: []\nproxy-groups: []\nrules: []\n', 'custom', '', null);
    this.metaOf(item.id).autoUpdate = false;
    this.persist();
    return item.id;
  }

  // ---- update (re-fetch subscription + userinfo) ---------------------------

  private async refreshOne(id: string): Promise<boolean> {
    const item: ProfileItem | undefined = this.find(id);
    if (item === undefined) {
      return false;
    }
    if (item.type !== 'url' || item.url === undefined || item.url === '') {
      return false;
    }
    this.updating.add(id);
    this.touch();
    try {
      const fetched = await fetchSubscription(item.url);
      if (!fetched.ok) {
        return false;
      }
      if (!writeProfileFile(item.path, fetched.content)) {
        return false;
      }
      const meta: ProfileMeta = this.metaOf(id);
      const now: number = Date.now();
      item.updatedAt = now;
      meta.lastUpdateMs = now;
      if (fetched.userinfo !== null) {
        meta.subscriptionInfo = fetched.userinfo;
      }
      this.persist();
      return true;
    } finally {
      this.updating.delete(id);
      this.touch();
    }
  }

  async updateProfile(id: string): Promise<boolean> {
    const ok: boolean = await this.refreshOne(id);
    if (ok && this.store.selectedProfileId === id && this.store.core.isConnected()) {
      await this.applyProfile(id);
    }
    return ok;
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
      const selected: ProfileItem | undefined = this.find(this.store.selectedProfileId);
      if (selected !== undefined && selected.type === 'url' && okCount > 0 && this.store.core.isConnected()) {
        await this.applyProfile(selected.id);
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
    this.persist();
    this.touch();
  }

  setProvidersPath(id: string, path: string): void {
    this.metaOf(id).providersPath = path;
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
    this.store.deleteProfile(id);
    this.metas.delete(id);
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

  // ---- auto-update scheduler (foreground only) -----------------------------

  private startAutoTimer(): void {
    if (this.autoTimer !== -1) {
      return;
    }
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
    if (this.autoRunning || this.store.filesDir === '') {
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
        await this.refreshOne(id);
      }
      const selected: ProfileItem | undefined = this.find(this.store.selectedProfileId);
      if (selected !== undefined && due.indexOf(selected.id) >= 0 && this.store.core.isConnected()) {
        await this.applyProfile(selected.id);
      }
    } finally {
      this.autoRunning = false;
    }
  }
}
