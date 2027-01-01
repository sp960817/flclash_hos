import { decodeLinks as decodeProfileLinks } from './ProfileApi';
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
import { asRecord, recNum, recStr, recStrArray } from './models/CoreModels';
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
    const decoded: Object[][] = await decodeProfileLinks(lines, AppStore.get().filesDir);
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
    if (/[\r\n]/.test(value)) {
      return JSON.stringify(value);
    }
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

  private static extraLines(rec: Record<string, Object>, known: string[]): string[] {
    const lines: string[] = [];
    for (const key of Object.keys(rec)) {
      if (known.indexOf(key) < 0) {
        lines.push(EditorApi.yamlString(key) + ': ' + EditorApi.yamlScalar(rec[key]));
      }
    }
    return lines;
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
      for (const extra of p.extraYaml) {
        lines.push('    ' + extra);
      }
      if (p.type === 'inline') {
        const payload: Object[] = [];
        for (const item of p.payload) {
          if (!isRule && item.startsWith('{')) {
            payload.push(yamlFlowValue(item, 0).value);
          } else {
            payload.push(item);
          }
        }
        lines.push('    payload: ' + JSON.stringify(payload));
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
    if (draft.parseError) {
      return '';
    }
    const lines: string[] = draft.extraYaml.slice();
    if (Object.keys(draft.dns).length > 0) {
      lines.push('dns: ' + JSON.stringify(draft.dns));
    }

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
        if (g.icon.trim() !== '') {
          lines.push('    icon: ' + EditorApi.yamlString(g.icon.trim()));
        }
        g.extraFields.forEach((value: Object, key: string) => {
          lines.push('    ' + EditorApi.yamlString(key) + ': ' + EditorApi.yamlScalar(value));
        });
        if (g.members.length > 0) {
          lines.push('    proxies: ' + JSON.stringify(g.members));
        }
        if (g.use.length > 0) {
          lines.push('    use: ' + JSON.stringify(g.use));
        }
        const test: boolean = g.type === 'url-test' || g.type === 'fallback' || g.type === 'load-balance';
        if ((test && g.url !== '') || g.healthKeys.indexOf('url') >= 0) {
          lines.push('    url: ' + EditorApi.yamlString(g.url));
        }
        if ((test && g.interval > 0) || g.healthKeys.indexOf('interval') >= 0) {
          lines.push('    interval: ' + g.interval.toString());
        }
        if (test || g.healthKeys.indexOf('timeout') >= 0) {
          lines.push('    timeout: ' + g.timeout.toString());
        }
        if (test || g.healthKeys.indexOf('lazy') >= 0) {
          lines.push('    lazy: ' + (g.lazy ? 'true' : 'false'));
        }
      }
    }

    if (draft.rules.length > 0) {
      lines.push('rules:');
      for (let i = 0; i < draft.rules.length; i++) {
        const rule: RuleDef = draft.rules[i];
        const value: string = rule.rawValue();
        const raw: string = rule.importedText !== '' && rule.importedValue === value ? rule.importedText : value;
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

  // ---- YAML → draft (D-1 edit round-trip) -----------------------------------

  /**
   * Parses a YAML profile (the subset `buildProfileYaml` emits, plus plain
   * hand-written Clash YAML) back into a builder draft: proxies (+ dialer
   * fields), proxy/rule providers, proxy-groups, rules. Other parsed keys are retained on save.
   */
  static parseProfileYaml(yaml: string): CustomProfileDraft {
    const draft: CustomProfileDraft = new CustomProfileDraft();
    const cur: YamlCursor = yamlPreprocess(yaml);
    if (cur.lines.length === 0) {
      return draft;
    }
    const doc: Object = yamlParseBlock(cur, cur.lines[0].indent);
    draft.parseError = cur.invalid || cur.pos !== cur.lines.length;
    const root: Record<string, Object> | null = asRecord(doc);
    if (root === null) {
      draft.parseError = true;
      return draft;
    }
    const dns = asRecord(root['dns']);
    if (root['dns'] !== undefined && dns === null) {
      draft.parseError = true;
      return draft;
    }
    draft.dns = dns ?? {};
    draft.extraYaml = EditorApi.extraLines(root, ['dns', 'proxies', 'proxy-providers', 'rule-providers', 'proxy-groups', 'rules']);
    // proxies
    const rawProxies: Object | undefined = root['proxies'];
    if (rawProxies !== undefined && Array.isArray(rawProxies)) {
      const proxies: Object[] = rawProxies as Object[];
      for (let i = 0; i < proxies.length; i++) {
        const rec: Record<string, Object> | null = asRecord(proxies[i]);
        if (rec === null) {
          continue;
        }
        const def: CustomProxyDef = new CustomProxyDef();
        def.id = util.generateRandomUUID(false);
        const keys: string[] = Object.keys(rec);
        for (let k = 0; k < keys.length; k++) {
          def.fields.set(keys[k], rec[keys[k]]);
        }
        const dialer: CustomDialerDef = new CustomDialerDef();
        let hasDialer: boolean = false;
        if (def.fields.has('dialer-proxy')) {
          dialer.dialerProxy = def.getString('dialer-proxy');
          def.fields.delete('dialer-proxy');
          hasDialer = true;
        }
        if (def.fields.has('interface-name')) {
          dialer.interfaceName = def.getString('interface-name');
          def.fields.delete('interface-name');
          hasDialer = true;
        }
        if (def.fields.has('routing-mark')) {
          dialer.routingMark = def.getNumber('routing-mark', 0);
          def.fields.delete('routing-mark');
          hasDialer = true;
        }
        if (def.fields.has('mptcp')) {
          const mv: Object | undefined = def.fields.get('mptcp');
          dialer.mptcp = mv === true || mv === 'true';
          def.fields.delete('mptcp');
          hasDialer = true;
        }
        if (hasDialer) {
          dialer.proxy = def.name();
          draft.dialers.push(dialer);
        }
        draft.proxies.push(def);
      }
    }
    EditorApi.parseProviderMap('proxy', root['proxy-providers'], draft.proxyProviders);
    EditorApi.parseProviderMap('rule', root['rule-providers'], draft.ruleProviders);
    // proxy-groups
    const rawGroups: Object | undefined = root['proxy-groups'];
    if (rawGroups !== undefined && Array.isArray(rawGroups)) {
      const groups: Object[] = rawGroups as Object[];
      for (let i = 0; i < groups.length; i++) {
        const rec: Record<string, Object> | null = asRecord(groups[i]);
        if (rec === null) {
          continue;
        }
        const g: CustomGroupDef = new CustomGroupDef();
        g.icon = recStr(rec, 'icon', '');
        for (const key of Object.keys(rec)) {
          if (['url', 'interval', 'timeout', 'lazy'].indexOf(key) >= 0) {
            g.healthKeys.push(key);
          } else if (['name', 'type', 'icon', 'proxies', 'use'].indexOf(key) < 0) {
            g.extraFields.set(key, rec[key]);
          }
        }
        g.name = recStr(rec, 'name', '');
        g.type = recStr(rec, 'type', 'select');
        g.members = recStrArray(rec, 'proxies');
        g.use = recStrArray(rec, 'use');
        g.url = recStr(rec, 'url', g.url);
        g.interval = recNum(rec, 'interval', g.interval);
        g.timeout = recNum(rec, 'timeout', g.timeout);
        const lazyVal: Object | undefined = rec['lazy'];
        if (typeof lazyVal === 'boolean') {
          g.lazy = lazyVal as boolean;
        }
        draft.groups.push(g);
      }
    }
    // rules
    const rawRules: Object | undefined = root['rules'];
    if (rawRules !== undefined && Array.isArray(rawRules)) {
      const rules: Object[] = rawRules as Object[];
      for (let i = 0; i < rules.length; i++) {
        const item: Object = rules[i];
        const raw: string = typeof item === 'string' ? item as string : JSON.stringify(item);
        if (raw.trim() === '') {
          continue;
        }
        const rule: RuleDef = RuleDef.parse(raw, util.generateRandomUUID(false));
        rule.importedText = raw;
        rule.importedValue = rule.rawValue();
        draft.rules.push(rule);
      }
    }
    return draft;
  }

  private static parseProviderMap(kind: string, raw: Object | undefined, out: CustomProviderDef[]): void {
    const rec: Record<string, Object> | null = asRecord(raw);
    if (rec === null) {
      return;
    }
    const names: string[] = Object.keys(rec);
    for (let i = 0; i < names.length; i++) {
      const body: Record<string, Object> | null = asRecord(rec[names[i]]);
      const p: CustomProviderDef = new CustomProviderDef();
      p.kind = kind;
      p.name = names[i];
      if (body === null) {
        out.push(p);
        continue;
      }
      p.type = recStr(body, 'type', 'http');
      p.behavior = recStr(body, 'behavior', kind === 'rule' ? 'classical' : '');
      p.format = recStr(body, 'format', kind === 'rule' ? 'yaml' : '');
      p.url = recStr(body, 'url', '');
      p.path = recStr(body, 'path', '');
      p.interval = recNum(body, 'interval', 86400);
      p.proxy = recStr(body, 'proxy', '');
      p.extraYaml = EditorApi.extraLines(body, ['type', 'behavior', 'format', 'url', 'path', 'interval', 'proxy', 'payload']);
      if (Array.isArray(body['payload'])) {
        const items: Object[] = body['payload'] as Object[];
        for (const item of items) {
          p.payload.push(typeof item === 'string' ? item as string : JSON.stringify(item));
        }
      }
      out.push(p);
    }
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

// ---- minimal YAML subset parser (used by EditorApi.parseProfileYaml) --------
//
// Covers the shapes a Clash/mihomo profile uses for the builder sections:
// block mappings, block sequences (including `- key: value` compact items),
// flow mappings/sequences `{a: b}` / `["x", "y"]` (JSON is valid YAML flow),
// single-quoted ('' escape) and double-quoted (JSON escapes) scalars, plain
// scalars (bool / number / string). Anchors, tags, multi-line block scalars
// and merge keys are not supported.

class YamlLine {
  indent: number = 0;
  text: string = '';
}

class YamlCursor {
  invalid: boolean = false;
  lines: YamlLine[] = [];
  pos: number = 0;
}

class YamlKeyValue {
  ok: boolean = false;
  key: string = '';
  value: string = '';
}

class YamlFlowResult {
  value: Object = '';
  next: number = 0;
}

function yamlSkipSpaces(s: string, from: number): number {
  let p: number = from;
  while (p < s.length && (s.charAt(p) === ' ' || s.charAt(p) === '\t')) {
    p++;
  }
  return p;
}

function yamlQuoteEnd(s: string, start: number): number {
  const quote: string = s.charAt(start);
  let p: number = start + 1;
  while (p < s.length) {
    const c: string = s.charAt(p);
    if (quote === '"') {
      if (c === '\\') {
        p += 2;
        continue;
      }
      if (c === '"') {
        return p + 1;
      }
    } else {
      if (c === '\'') {
        if (p + 1 < s.length && s.charAt(p + 1) === '\'') {
          p += 2;
          continue;
        }
        return p + 1;
      }
    }
    p++;
  }
  return s.length;
}

function yamlScalarText(raw: string): Object {
  const t: string = raw.trim();
  if (t === '') {
    return '';
  }
  const first: string = t.charAt(0);
  if (first === '\'') {
    let inner: string = t.substring(1);
    if (inner.length > 0 && inner.charAt(inner.length - 1) === '\'') {
      inner = inner.substring(0, inner.length - 1);
    }
    return inner.split('\'\'').join('\'');
  }
  if (first === '"') {
    try {
      const parsed: Object = JSON.parse(t) as Object;
      return typeof parsed === 'string' ? parsed : t;
    } catch (err) {
      let inner: string = t.substring(1);
      if (inner.length > 0 && inner.charAt(inner.length - 1) === '"') {
        inner = inner.substring(0, inner.length - 1);
      }
      return inner;
    }
  }
  if (t === 'true') {
    return true;
  }
  if (t === 'false') {
    return false;
  }
  if (t === 'null' || t === '~') {
    return '';
  }
  if (/^-?\d+$/.test(t)) {
    const n: number = Number(t);
    if (isFinite(n)) {
      return Math.trunc(n);
    }
  }
  if (/^-?\d+\.\d+$/.test(t)) {
    const n: number = Number(t);
    if (isFinite(n)) {
      return n;
    }
  }
  return t;
}

function yamlFlowKey(s: string, start: number): YamlFlowResult {
  const res: YamlFlowResult = new YamlFlowResult();
  let p: number = yamlSkipSpaces(s, start);
  if (p >= s.length) {
    res.value = '';
    res.next = p;
    return res;
  }
  const c: string = s.charAt(p);
  if (c === '\'' || c === '"') {
    const end: number = yamlQuoteEnd(s, p);
    res.value = yamlScalarText(s.substring(p, end));
    res.next = end;
    return res;
  }
  let q: number = p;
  while (q < s.length) {
    const ch: string = s.charAt(q);
    if (ch === ':' || ch === ',' || ch === '}' || ch === ']') {
      break;
    }
    q++;
  }
  res.value = s.substring(p, q).trim();
  res.next = q;
  return res;
}

function yamlFlowValue(s: string, start: number): YamlFlowResult {
  const res: YamlFlowResult = new YamlFlowResult();
  let p: number = yamlSkipSpaces(s, start);
  if (p >= s.length) {
    res.value = '';
    res.next = p;
    return res;
  }
  const c: string = s.charAt(p);
  if (c === '{') {
    const map: Record<string, Object> = {};
    p = yamlSkipSpaces(s, p + 1);
    while (p < s.length && s.charAt(p) !== '}') {
      const keyRes: YamlFlowResult = yamlFlowKey(s, p);
      p = yamlSkipSpaces(s, keyRes.next);
      if (p < s.length && s.charAt(p) === ':') {
        p++;
      }
      const valRes: YamlFlowResult = yamlFlowValue(s, p);
      if (valRes.next <= p) {
        break;
      }
      const key: string = String(keyRes.value);
      if (key !== '') {
        map[key] = valRes.value;
      }
      p = yamlSkipSpaces(s, valRes.next);
      if (p < s.length && s.charAt(p) === ',') {
        p = yamlSkipSpaces(s, p + 1);
      }
    }
    res.value = map;
    res.next = p < s.length ? p + 1 : p;
    return res;
  }
  if (c === '[') {
    const list: Object[] = [];
    p = yamlSkipSpaces(s, p + 1);
    while (p < s.length && s.charAt(p) !== ']') {
      const valRes: YamlFlowResult = yamlFlowValue(s, p);
      if (valRes.next <= p) {
        break;
      }
      list.push(valRes.value);
      p = yamlSkipSpaces(s, valRes.next);
      if (p < s.length && s.charAt(p) === ',') {
        p = yamlSkipSpaces(s, p + 1);
      }
    }
    res.value = list;
    res.next = p < s.length ? p + 1 : p;
    return res;
  }
  if (c === '\'' || c === '"') {
    const end: number = yamlQuoteEnd(s, p);
    res.value = yamlScalarText(s.substring(p, end));
    res.next = end;
    return res;
  }
  let q: number = p;
  while (q < s.length) {
    const ch: string = s.charAt(q);
    if (ch === ',' || ch === '}' || ch === ']') {
      break;
    }
    q++;
  }
  res.value = yamlScalarText(s.substring(p, q));
  res.next = q;
  return res;
}

function yamlSplitKey(text: string): YamlKeyValue {
  const out: YamlKeyValue = new YamlKeyValue();
  if (text === '') {
    return out;
  }
  const first: string = text.charAt(0);
  let p: number = 0;
  let key: string = '';
  if (first === '\'' || first === '"') {
    const end: number = yamlQuoteEnd(text, 0);
    key = String(yamlScalarText(text.substring(0, end)));
    p = yamlSkipSpaces(text, end);
    if (p >= text.length || text.charAt(p) !== ':') {
      return out;
    }
    p++;
  } else {
    let colon: number = -1;
    for (let i = 0; i < text.length; i++) {
      if (text.charAt(i) === ':') {
        if (i + 1 >= text.length || text.charAt(i + 1) === ' ') {
          colon = i;
          break;
        }
      }
    }
    if (colon < 0) {
      return out;
    }
    key = text.substring(0, colon).trim();
    p = colon + 1;
  }
  out.ok = true;
  out.key = key;
  out.value = text.substring(p).trim();
  return out;
}

function yamlPreprocess(text: string): YamlCursor {
  const cur: YamlCursor = new YamlCursor();
  const rawLines: string[] = text.replace(/\r\n/g, '\n').split('\n');
  for (let i = 0; i < rawLines.length; i++) {
    const raw: string = rawLines[i];
    let indent: number = 0;
    while (indent < raw.length && raw.charAt(indent) === ' ') {
      indent++;
    }
    let end: number = raw.length;
    while (end > indent && (raw.charAt(end - 1) === ' ' || raw.charAt(end - 1) === '\r' ||
      raw.charAt(end - 1) === '\t')) {
      end--;
    }
    // Only whitespace-delimited # starts a comment. URL fragments and quoted
    // hashes belong to the icon (or another scalar).
    for (let j = indent; j < end; j++) {
      const ch: string = raw.charAt(j);
      if (ch === '#' && (j === indent || /\s/.test(raw.charAt(j - 1)))) {
        end = j;
        break;
      }
      if ((ch === "'" || ch === '"') && (j === indent || /[\s,:{\[]/.test(raw.charAt(j - 1)))) {
        j = yamlQuoteEnd(raw, j) - 1;
      }
    }
    let body: string = raw.substring(indent, end).trimEnd();
    if (body === '' || body.charAt(0) === '#') {
      continue;
    }
    // Read literal blocks before comment stripping or compact mapping expansion
    // touches their content. Unsupported folding / explicit indentation must
    // never leave a partially parsed profile writable.
    const sequence: boolean = body.startsWith('- ');
    const header: string = sequence ? body.substring(2).trim() : body;
    const mapping: YamlKeyValue = yamlSplitKey(header);
    const marker: string = mapping.ok ? mapping.value : header;
    if (/^[|>]/.test(marker)) {
      if (!/^\|[-+]?$/.test(marker)) {
        cur.invalid = true;
      } else {
        const parent: number = indent + (sequence && mapping.ok ? 2 : 0);
        let depth: number = -1;
        let literal: string = '';
        while (i + 1 < rawLines.length) {
          const part: string = rawLines[i + 1];
          const blank: boolean = part.trim() === '';
          const spaces: number = part.length - part.trimStart().length;
          if (!blank && spaces <= parent) {
            break;
          }
          if (!blank && depth < 0) {
            depth = spaces;
          }
          if (!blank && spaces < depth) {
            cur.invalid = true;
            break;
          }
          i++;
          literal += depth < 0 ? '' : part.substring(depth);
          if (i + 1 < rawLines.length) {
            literal += '\n';
          }
        }
        if (marker !== '|+') {
          const clipped: string = literal.replace(/\n+$/, '');
          literal = marker === '|' && clipped !== '' && literal.endsWith('\n') ? clipped + '\n' : clipped;
        }
        body = body.substring(0, body.length - marker.length) + JSON.stringify(literal);
      }
    }
    if (body.startsWith('- ')) {
      const rest: string = body.substring(2).trim();
      const restFirst: string = rest !== '' ? rest.charAt(0) : '';
      if (rest !== '' && restFirst !== '{' && restFirst !== '[') {
        const pair: YamlKeyValue = yamlSplitKey(rest);
        if (pair.ok) {
          // compact mapping item: `- key: value` == `-\n  key: value`
          const dash: YamlLine = new YamlLine();
          dash.indent = indent;
          dash.text = '-';
          const entry: YamlLine = new YamlLine();
          entry.indent = indent + 2;
          entry.text = rest;
          cur.lines.push(dash);
          cur.lines.push(entry);
          continue;
        }
      }
    }
    const line: YamlLine = new YamlLine();
    line.indent = indent;
    line.text = body;
    cur.lines.push(line);
  }
  return cur;
}

function yamlParseBlock(cur: YamlCursor, indent: number): Object {
  if (cur.pos >= cur.lines.length) {
    return '';
  }
  const first: YamlLine = cur.lines[cur.pos];
  const blockIndent: number = first.indent < indent ? indent : first.indent;
  if (first.indent !== blockIndent) {
    return '';
  }
  if (first.text === '-' || first.text.startsWith('- ')) {
    const list: Object[] = [];
    while (cur.pos < cur.lines.length) {
      const line: YamlLine = cur.lines[cur.pos];
      if (line.indent !== blockIndent) {
        break;
      }
      if (!(line.text === '-' || line.text.startsWith('- '))) {
        break;
      }
      const rest: string = line.text === '-' ? '' : line.text.substring(2).trim();
      cur.pos++;
      if (rest === '') {
        if (cur.pos < cur.lines.length && cur.lines[cur.pos].indent > line.indent) {
          list.push(yamlParseBlock(cur, cur.lines[cur.pos].indent));
        } else {
          list.push('');
        }
      } else {
        const restFirst: string = rest.charAt(0);
        if (restFirst === '{' || restFirst === '[') {
          list.push(yamlFlowValue(rest, 0).value);
        } else {
          list.push(yamlScalarText(rest));
        }
      }
    }
    return list;
  }
  const map: Record<string, Object> = {};
  while (cur.pos < cur.lines.length) {
    const line: YamlLine = cur.lines[cur.pos];
    if (line.indent !== blockIndent) {
      break;
    }
    if (line.text === '-' || line.text.startsWith('- ')) {
      break;
    }
    const pair: YamlKeyValue = yamlSplitKey(line.text);
    cur.pos++;
    if (!pair.ok || pair.key === '') {
      if (line.text !== '---' && line.text !== '...') {
        cur.invalid = true;
      }
      continue;
    }
    if (pair.value !== '') {
      const valFirst: string = pair.value.charAt(0);
      if (valFirst === '{' || valFirst === '[') {
        map[pair.key] = yamlFlowValue(pair.value, 0).value;
      } else {
        map[pair.key] = yamlScalarText(pair.value);
      }
    } else if (cur.pos < cur.lines.length && (cur.lines[cur.pos].indent > line.indent ||
      (cur.lines[cur.pos].indent === line.indent &&
        (cur.lines[cur.pos].text === '-' || cur.lines[cur.pos].text.startsWith('- '))))) {
      map[pair.key] = yamlParseBlock(cur, cur.lines[cur.pos].indent);
    } else {
      map[pair.key] = '';
    }
  }
  return map;
}
