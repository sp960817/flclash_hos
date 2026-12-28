/**
 * WS3b — editors & builders service layer.
 *
 * Wraps the concord RPCs used by the rule / filter forms and the custom
 * profile builder (`validate.proxies`, `validate.filters`,
 * `convert.encodeLinks`, `convert.decodeLinks`) and turns a
 * `CustomProfileDraft` into a Clash/mihomo profile YAML saved as a local
 * profile.
 *
 * Custom profile persistence format (identical to AppStore's profile store in
 * services/AppStore.ets so ProfilesView / WS3's ProfilesState read it):
 *   <filesDir>/profiles/<uuid>.yaml   — the profile YAML text
 *   <filesDir>/profiles.json          — {"profiles":[ProfileItem...],"selectedId":""}
 *     ProfileItem = {id, name, type:'inline', path, url:'', selected:false, updatedAt}
 *
 * `saveCustomProfile(name, yaml)` prefers AppStore.addProfileFromContent()
 * (which writes both files and notifies the store). When AppStore has not
 * been initialised (filesDir === '') the caller may pass an explicit filesDir
 * to `saveCustomProfile(name, yaml, filesDir)`; that path writes the same two
 * files directly. Integration/WS3 can therefore also call
 * `EditorApi.buildProfileYaml(draft)` itself and hand the YAML to its store.
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { AppStore } from './AppStore';
import { ConcordCore, Params } from './ConcordCore';
import {
  CustomDialerDef,
  CustomGroupDef,
  CustomProfileDraft,
  CustomProviderDef,
  CustomProxyDef,
  RuleDef,
  SaveProfileResult
} from './models/EditorModels';

class PersistedProfileEntry {
  id: string = '';
  name: string = '';
  type: string = 'inline';
  path: string = '';
  url: string = '';
  selected: boolean = false;
  updatedAt: number = 0;
}

class PersistedProfilesFile {
  profiles: PersistedProfileEntry[] = [];
  selectedId: string = '';
}

export class EditorApi {
  // ---- concord RPCs --------------------------------------------------------

  private static parseIssueMap(result: Object | null): Map<number, string> {
    const out: Map<number, string> = new Map<number, string>();
    if (result === null) {
      return out;
    }
    const obj: Record<string, Object> = result as Record<string, Object>;
    const issuesVal: Object | undefined = obj['issues'];
    if (issuesVal === undefined || !Array.isArray(issuesVal)) {
      return out;
    }
    const arr: Object[] = issuesVal as Object[];
    for (let i = 0; i < arr.length; i++) {
      const item: Object = arr[i];
      if (item === null || typeof item !== 'object') {
        continue;
      }
      const rec: Record<string, Object> = item as Record<string, Object>;
      const idx: Object | undefined = rec['index'];
      const msg: Object | undefined = rec['message'];
      if (typeof idx === 'number' && typeof msg === 'string') {
        out.set(idx as number, msg as string);
      }
    }
    return out;
  }

  /** `validate.proxies` → index → error message. Rejects when the core is unavailable. */
  static async validateProxies(proxies: Object[]): Promise<Map<number, string>> {
    const result: Object | null = await ConcordCore.get().request(
      'validate.proxies', new Params().set('proxies', proxies).build());
    return EditorApi.parseIssueMap(result);
  }

  /** `validate.filters` → index → error message. Rejects when the core is unavailable. */
  static async validateFilters(filters: string[]): Promise<Map<number, string>> {
    const result: Object | null = await ConcordCore.get().request(
      'validate.filters', new Params().set('filters', filters).build());
    return EditorApi.parseIssueMap(result);
  }

  /** `convert.encodeLinks` → share links for the given proxy objects. */
  static async encodeLinks(proxies: Object[]): Promise<string[]> {
    const out: string[] = [];
    const result: Object | null = await ConcordCore.get().request(
      'convert.encodeLinks', new Params().set('proxies', proxies).build());
    if (result === null) {
      return out;
    }
    const obj: Record<string, Object> = result as Record<string, Object>;
    const linksVal: Object | undefined = obj['links'];
    if (linksVal === undefined || !Array.isArray(linksVal)) {
      return out;
    }
    const arr: Object[] = linksVal as Object[];
    for (let i = 0; i < arr.length; i++) {
      if (typeof arr[i] === 'string') {
        out.push(arr[i] as string);
      }
    }
    return out;
  }

  /** `convert.decodeLinks {lines}` → one proxy-object list per input line. */
  static async decodeLinks(lines: string[]): Promise<Object[][]> {
    const out: Object[][] = [];
    const result: Object | null = await ConcordCore.get().request(
      'convert.decodeLinks', new Params().set('lines', lines).build());
    if (result === null) {
      return out;
    }
    const obj: Record<string, Object> = result as Record<string, Object>;
    const resultsVal: Object | undefined = obj['results'];
    if (resultsVal === undefined || !Array.isArray(resultsVal)) {
      return out;
    }
    const arr: Object[] = resultsVal as Object[];
    for (let i = 0; i < arr.length; i++) {
      const entry: Object = arr[i];
      const list: Object[] = [];
      if (Array.isArray(entry)) {
        const inner: Object[] = entry as Object[];
        for (let j = 0; j < inner.length; j++) {
          list.push(inner[j]);
        }
      }
      out.push(list);
    }
    return out;
  }

  // ---- proxy object conversion ---------------------------------------------

  static proxyToObject(def: CustomProxyDef): Record<string, Object> {
    const out: Record<string, Object> = {};
    def.fields.forEach((v: Object, k: string) => {
      out[k] = v;
    });
    return out;
  }

  static proxyDefFromObject(obj: Object, index: number): CustomProxyDef {
    const def: CustomProxyDef = new CustomProxyDef();
    def.id = util.generateRandomUUID(false);
    if (obj !== null && typeof obj === 'object') {
      const rec: Record<string, Object> = obj as Record<string, Object>;
      const keys: string[] = Object.keys(rec);
      for (let i = 0; i < keys.length; i++) {
        def.fields.set(keys[i], rec[keys[i]]);
      }
    }
    if (def.name() === '') {
      def.fields.set('name', 'proxy-' + (index + 1).toString());
    }
    if (def.getString('type') === '') {
      def.fields.set('type', 'ss');
    }
    return def;
  }

  /** Parses pasted share links (one per line) through `convert.decodeLinks`. */
  static async decodeLinkText(text: string): Promise<CustomProxyDef[]> {
    const lines: string[] = [];
    const raw: string[] = text.split('\n');
    for (let i = 0; i < raw.length; i++) {
      const line: string = raw[i].trim();
      if (line !== '') {
        lines.push(line);
      }
    }
    if (lines.length === 0) {
      return [];
    }
    const decoded: Object[][] = await EditorApi.decodeLinks(lines);
    const out: CustomProxyDef[] = [];
    for (let i = 0; i < decoded.length; i++) {
      const group: Object[] = decoded[i];
      for (let j = 0; j < group.length; j++) {
        out.push(EditorApi.proxyDefFromObject(group[j], out.length));
      }
    }
    return out;
  }

  /** Validates the draft's proxies through `validate.proxies` (index → message). */
  static async validateDraftProxies(draft: CustomProfileDraft): Promise<Map<number, string>> {
    const objs: Object[] = [];
    for (let i = 0; i < draft.proxies.length; i++) {
      objs.push(EditorApi.proxyToObject(draft.proxies[i]));
    }
    if (objs.length === 0) {
      return new Map<number, string>();
    }
    return await EditorApi.validateProxies(objs);
  }

  /** Encodes the draft's proxies to share links through `convert.encodeLinks`. */
  static async encodeDraftLinks(draft: CustomProfileDraft): Promise<string[]> {
    const objs: Object[] = [];
    for (let i = 0; i < draft.proxies.length; i++) {
      objs.push(EditorApi.proxyToObject(draft.proxies[i]));
    }
    if (objs.length === 0) {
      return [];
    }
    return await EditorApi.encodeLinks(objs);
  }

  // ---- YAML emission --------------------------------------------------------

  /** Safe YAML scalar for a string (single-quotes when needed). */
  static yamlString(value: string): string {
    if (value === '') {
      return "''";
    }
    const safeChars: boolean = /^[A-Za-z0-9_./:@+\-]+$/.test(value);
    const first: string = value.charAt(0);
    const riskyStart: boolean = first === ':' || first === '-' || first === '?' || first === '@' ||
      first === '`' || first === '!' || first === '&' || first === '*' || first === '%' || first === '{';
    const lower: string = value.toLowerCase();
    const reserved: string = '|true|false|null|yes|no|on|off|~|';
    const numeric: boolean = !isNaN(Number(value)) && value.trim() !== '';
    if (safeChars && !riskyStart && reserved.indexOf('|' + lower + '|') < 0 && !numeric) {
      return value;
    }
    return "'" + value.split("'").join("''") + "'";
  }

  static yamlScalar(value: Object): string {
    if (value === null || value === undefined) {
      return "''";
    }
    if (typeof value === 'string') {
      return EditorApi.yamlString(value as string);
    }
    if (typeof value === 'number') {
      const n: number = value as number;
      return isFinite(n) ? n.toString() : "''";
    }
    if (typeof value === 'boolean') {
      return (value as boolean) ? 'true' : 'false';
    }
    // nested definition (ws-opts, headers, ...) — JSON flow value is valid YAML
    return JSON.stringify(value);
  }

  private static flowMap(rec: Record<string, Object>): string {
    const keys: string[] = Object.keys(rec);
    const parts: string[] = [];
    for (let i = 0; i < keys.length; i++) {
      parts.push(keys[i] + ': ' + EditorApi.yamlScalar(rec[keys[i]]));
    }
    return '{' + parts.join(', ') + '}';
  }

  private static applyDialer(rec: Record<string, Object>, dialer: CustomDialerDef): void {
    if (dialer.dialerProxy !== '') {
      rec['dialer-proxy'] = dialer.dialerProxy;
    }
    if (dialer.interfaceName !== '') {
      rec['interface-name'] = dialer.interfaceName;
    }
    if (dialer.routingMark > 0) {
      rec['routing-mark'] = dialer.routingMark;
    }
    if (dialer.mptcp) {
      rec['mptcp'] = true;
    }
  }

  private static providerLines(items: CustomProviderDef[], isRule: boolean, lines: string[]): void {
    for (let i = 0; i < items.length; i++) {
      const p: CustomProviderDef = items[i];
      const name: string = p.name.trim();
      if (name === '') {
        continue;
      }
      lines.push('  ' + EditorApi.yamlString(name) + ':');
      if (isRule) {
        lines.push('    behavior: ' + EditorApi.yamlString(p.behavior));
        lines.push('    format: ' + EditorApi.yamlString(p.format));
      }
      lines.push('    type: ' + EditorApi.yamlString(p.type));
      if (p.type === 'inline') {
        lines.push('    payload: ' + JSON.stringify(p.payload));
      } else {
        if (p.url !== '') {
          lines.push('    url: ' + EditorApi.yamlString(p.url));
        }
        if (p.path !== '') {
          lines.push('    path: ' + EditorApi.yamlString(p.path));
        }
        if (p.type === 'http' && p.interval > 0) {
          lines.push('    interval: ' + p.interval.toString());
        }
      }
      if (p.proxy !== '') {
        lines.push('    proxy: ' + EditorApi.yamlString(p.proxy));
      }
    }
  }

  /** Builds a complete Clash/mihomo profile YAML from the builder draft. */
  static buildProfileYaml(draft: CustomProfileDraft): string {
    const lines: string[] = [];

    if (draft.proxies.length > 0) {
      lines.push('proxies:');
      for (let i = 0; i < draft.proxies.length; i++) {
        const def: CustomProxyDef = draft.proxies[i];
        const rec: Record<string, Object> = EditorApi.proxyToObject(def);
        const proxyName: string = def.name();
        for (let d = 0; d < draft.dialers.length; d++) {
          if (draft.dialers[d].proxy === proxyName) {
            EditorApi.applyDialer(rec, draft.dialers[d]);
          }
        }
        lines.push('  - ' + EditorApi.flowMap(rec));
      }
    }

    if (draft.proxyProviders.length > 0) {
      lines.push('proxy-providers:');
      EditorApi.providerLines(draft.proxyProviders, false, lines);
    }

    if (draft.ruleProviders.length > 0) {
      lines.push('rule-providers:');
      EditorApi.providerLines(draft.ruleProviders, true, lines);
    }

    if (draft.groups.length > 0) {
      lines.push('proxy-groups:');
      for (let i = 0; i < draft.groups.length; i++) {
        const g: CustomGroupDef = draft.groups[i];
        const name: string = g.name.trim();
        if (name === '') {
          continue;
        }
        lines.push('  - name: ' + EditorApi.yamlString(name));
        lines.push('    type: ' + EditorApi.yamlString(g.type));
        if (g.members.length > 0) {
          lines.push('    proxies: ' + JSON.stringify(g.members));
        }
        if (g.use.length > 0) {
          lines.push('    use: ' + JSON.stringify(g.use));
        }
        if (g.type === 'url-test' || g.type === 'fallback' || g.type === 'load-balance') {
          if (g.url !== '') {
            lines.push('    url: ' + EditorApi.yamlString(g.url));
          }
          if (g.interval > 0) {
            lines.push('    interval: ' + g.interval.toString());
          }
          lines.push('    timeout: ' + g.timeout.toString());
          lines.push('    lazy: ' + (g.lazy ? 'true' : 'false'));
        }
      }
    }

    if (draft.rules.length > 0) {
      lines.push('rules:');
      for (let i = 0; i < draft.rules.length; i++) {
        const raw: string = draft.rules[i].rawValue();
        if (raw !== '') {
          lines.push('  - ' + EditorApi.yamlString(raw));
        }
      }
    }

    if (lines.length === 0) {
      return '';
    }
    return lines.join('\n') + '\n';
  }

  // ---- persistence ----------------------------------------------------------

  private static readText(path: string): string {
    try {
      if (!fs.accessSync(path)) {
        return '';
      }
      return fs.readTextSync(path);
    } catch (err) {
      return '';
    }
  }

  private static writeText(path: string, text: string): boolean {
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      fs.writeSync(file.fd, text);
      fs.closeSync(file);
      return true;
    } catch (err) {
      return false;
    }
  }

  /**
   * Standalone writer: same format as AppStore.addProfileFromContent():
   *   <filesDir>/profiles/<uuid>.yaml + entry appended to <filesDir>/profiles.json.
   */
  static saveCustomProfileToDir(filesDir: string, name: string, yaml: string): SaveProfileResult {
    if (filesDir === '') {
      return new SaveProfileResult(false, '', '', 'not_ready');
    }
    const dir: string = filesDir + '/profiles';
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir);
      }
    } catch (err) {
      // exists or cannot be created — writeText reports failure below
    }
    const id: string = util.generateRandomUUID(false);
    const path: string = dir + '/' + id + '.yaml';
    if (!EditorApi.writeText(path, yaml)) {
      return new SaveProfileResult(false, '', '', 'write_failed');
    }

    const profilesPath: string = filesDir + '/profiles.json';
    const payload: PersistedProfilesFile = new PersistedProfilesFile();
    const existing: string = EditorApi.readText(profilesPath);
    if (existing !== '') {
      try {
        const parsed: PersistedProfilesFile = JSON.parse(existing) as PersistedProfilesFile;
        if (parsed !== null && Array.isArray(parsed.profiles)) {
          payload.profiles = parsed.profiles;
          payload.selectedId = parsed.selectedId !== undefined ? parsed.selectedId : '';
        }
      } catch (err) {
        // corrupt file — start a fresh list
      }
    }
    const entry: PersistedProfileEntry = new PersistedProfileEntry();
    entry.id = id;
    entry.name = name;
    entry.type = 'inline';
    entry.path = path;
    entry.url = '';
    entry.selected = false;
    entry.updatedAt = Date.now();
    payload.profiles.push(entry);
    EditorApi.writeText(profilesPath, JSON.stringify(payload));
    return new SaveProfileResult(true, id, path, '');
  }

  /**
   * Saves the generated YAML as a new local profile.
   * Default path: AppStore.addProfileFromContent (writes filesDir/profiles +
   * profiles.json + notifies). With an explicit `filesDir` the same two files
   * are written directly (for callers outside the UI store process).
   */
  static saveCustomProfile(name: string, yaml: string, filesDir: string = ''): SaveProfileResult {
    const n: string = name.trim();
    if (n === '') {
      return new SaveProfileResult(false, '', '', 'name');
    }
    if (yaml.trim() === '') {
      return new SaveProfileResult(false, '', '', 'empty');
    }
    if (filesDir !== '') {
      return EditorApi.saveCustomProfileToDir(filesDir, n, yaml);
    }
    const store: AppStore = AppStore.get();
    if (store.filesDir === '') {
      return new SaveProfileResult(false, '', '', 'not_ready');
    }
    try {
      const item = store.addProfileFromContent(n, yaml, 'inline', '');
      return new SaveProfileResult(true, item.id, item.path, '');
    } catch (err) {
      return new SaveProfileResult(false, '', '', 'store_failed');
    }
  }
}
