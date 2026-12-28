/**
 * MITM API surface (WS7): the 12 `mitm.*` concord RPCs plus the local MITM
 * preferences and the compose-recipe apply that writes them over the active
 * profile's `mitm` section.
 *
 * WHY A RECIPE: concord's `config.patch` has no `mitm` field (schema
 * ConfigPatchParams) — MITM is configuration, not runtime state: `enable`,
 * `hostname`, `modules` … live in the profile's `mitm` section
 * (crates/config/src/mitm/mod.rs MitmSection). The only host-side way to
 * write it without editing the user's profile file is a compose recipe
 * (`config.apply source.compose`) whose `patch` merges `/mitm`
 * (docs/usage.md "Making A Profile From A Recipe"):
 *
 *   source: { path: <active profile file> }
 *   patch:  [{ op: merge, path: /mitm, value: { enable, hostname, ...,
 *              modules: [{name, path, enabled}] } }]
 *
 * `options.mitmCapture` of the same apply turns the exchange capture on
 * (`mitm.query` / `mitm.exchanges` only hold exchanges while it is on).
 *
 * Module files are written to `<filesDir>/mitm/modules/<name>.sgmodule`;
 * `path` in a module spec is relative to `<filesDir>/mitm` (the core's
 * home == filesDir, see ConcordCore.afterHandshake core.init).
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { ConcordCore, Params } from './ConcordCore';
import { AppStore } from './AppStore';
import { RpcParams } from './JsonRpc';
import {
  MitmBody,
  MitmCertificateInfo,
  MitmExchangeDetail,
  MitmExchangeList,
  MitmFilter,
  MitmModuleSpec,
  MitmModuleStatusList,
  MitmModuleView,
  MitmPrefs,
  MitmQueryAnswer,
  MitmScriptOutput,
  MitmValidateResult,
  parseMitmBodyResult,
  parseMitmCertificateEnvelope,
  parseMitmExchangeResult,
  parseMitmExchangesResult,
  parseMitmModuleStatusList,
  parseMitmModuleView,
  parseMitmPem,
  parseMitmPrefs,
  parseMitmQueryAnswer,
  parseMitmScriptOutput,
  parseMitmValidateResult
} from './models/MitmModels';

export const MITM_PREFS_FILE: string = 'mitm-prefs.json';
export const MITM_DIR_NAME: string = 'mitm';
export const MITM_MODULES_SUBDIR: string = 'modules';

// ---------------------------------------------------------------------------
// Local prefs + module files
// ---------------------------------------------------------------------------

export class MitmStore {
  static prefsPath(filesDir: string): string {
    return filesDir + '/' + MITM_PREFS_FILE;
  }

  static modulesDir(filesDir: string): string {
    return filesDir + '/' + MITM_DIR_NAME + '/' + MITM_MODULES_SUBDIR;
  }

  /** Loads `<filesDir>/mitm-prefs.json`; defaults on absence / corruption. */
  static loadPrefs(filesDir: string): MitmPrefs {
    if (filesDir === '') {
      return new MitmPrefs();
    }
    const text: string = MitmStore.readText(MitmStore.prefsPath(filesDir));
    if (text === '') {
      return new MitmPrefs();
    }
    try {
      return parseMitmPrefs(JSON.parse(text) as Object);
    } catch (err) {
      return new MitmPrefs();
    }
  }

  static savePrefs(filesDir: string, prefs: MitmPrefs): boolean {
    if (filesDir === '') {
      return false;
    }
    return MitmStore.writeText(MitmStore.prefsPath(filesDir), JSON.stringify(prefs));
  }

  static readText(path: string): string {
    try {
      if (!fs.accessSync(path)) {
        return '';
      }
      return fs.readTextSync(path);
    } catch (err) {
      return '';
    }
  }

  static writeText(path: string, text: string): boolean {
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      try {
        fs.writeSync(file.fd, text);
      } finally {
        fs.closeSync(file);
      }
      return true;
    } catch (err) {
      return false;
    }
  }

  static ensureDir(dir: string): boolean {
    try {
      if (fs.accessSync(dir)) {
        return true;
      }
      fs.mkdirSync(dir);
      return true;
    } catch (err) {
      try {
        return fs.accessSync(dir);
      } catch (inner) {
        return false;
      }
    }
  }

  /** File name (no extension) safe for the app sandbox: [a-z0-9._-], no leading dot. */
  static safeName(name: string): string {
    const trimmed: string = name.trim().toLowerCase();
    let out: string = '';
    for (let i = 0; i < trimmed.length; i++) {
      const ch: string = trimmed.charAt(i);
      const code: number = trimmed.charCodeAt(i);
      const isLower: boolean = code >= 97 && code <= 122;
      const isDigit: boolean = code >= 48 && code <= 57;
      if (isLower || isDigit || ch === '.' || ch === '-' || ch === '_') {
        out += ch;
      } else {
        out += '_';
      }
    }
    while (out.startsWith('.')) {
      out = out.substring(1);
    }
    if (out.length > 64) {
      out = out.substring(0, 64);
    }
    return out;
  }

  /** Writes module text into `<filesDir>/mitm/modules/<name>.sgmodule`; returns spec path or ''. */
  static writeModule(filesDir: string, name: string, text: string): string {
    const base: string = MitmStore.safeName(name);
    if (filesDir === '' || base === '') {
      return '';
    }
    const dir: string = MitmStore.modulesDir(filesDir);
    if (!MitmStore.ensureDir(filesDir + '/' + MITM_DIR_NAME) || !MitmStore.ensureDir(dir)) {
      return '';
    }
    const rel: string = MITM_MODULES_SUBDIR + '/' + base + '.sgmodule';
    if (!MitmStore.writeText(filesDir + '/' + MITM_DIR_NAME + '/' + rel, text)) {
      return '';
    }
    return rel;
  }

  static readModule(filesDir: string, path: string): string {
    if (filesDir === '' || path === '') {
      return '';
    }
    return MitmStore.readText(filesDir + '/' + MITM_DIR_NAME + '/' + path);
  }

  static deleteModuleFile(filesDir: string, path: string): void {
    if (filesDir === '' || path === '') {
      return;
    }
    try {
      const full: string = filesDir + '/' + MITM_DIR_NAME + '/' + path;
      if (fs.accessSync(full)) {
        fs.unlinkSync(full);
      }
    } catch (err) {
      // best effort
    }
  }
}

// ---------------------------------------------------------------------------
// RPC wrappers (all through ConcordCore.get().request — the WS0 hook)
// ---------------------------------------------------------------------------

export class MitmApi {
  private static core(): ConcordCore {
    return ConcordCore.get();
  }

  /** mitm.certificate -> the CA info, or null while no CA exists. */
  static async certificate(): Promise<MitmCertificateInfo | null> {
    const res = await MitmApi.core().request('mitm.certificate');
    return parseMitmCertificateEnvelope(res);
  }

  /** mitm.generateCertificate -> new CA info. */
  static async generateCertificate(): Promise<MitmCertificateInfo | null> {
    const res = await MitmApi.core().request('mitm.generateCertificate', null, 30000);
    return parseMitmCertificateEnvelope(res);
  }

  /** mitm.issueCertificate {host} -> PEM of a leaf issued for `host`. */
  static async issueCertificate(host: string): Promise<string> {
    const res = await MitmApi.core().request('mitm.issueCertificate',
      new Params().set('host', host).build(), 30000);
    return parseMitmPem(res);
  }

  /** mitm.validate {config} -> issues + views of a `mitm` section map. */
  static async validate(config: Record<string, Object>): Promise<MitmValidateResult> {
    const res = await MitmApi.core().request('mitm.validate', new Params().set('config', config).build());
    return parseMitmValidateResult(res);
  }

  /** mitm.readModule {text, arguments, attachments, language} -> MitmModuleView. */
  static async readModule(text: string, args: Record<string, string>, attachments: Record<string, string>,
    language: string): Promise<MitmModuleView> {
    const res = await MitmApi.core().request('mitm.readModule',
      new Params().set('text', text).set('arguments', args).set('attachments', attachments)
        .set('language', language).build());
    return parseMitmModuleView(res);
  }

  /** mitm.moduleStatus -> the modules the profile in force names, in order. */
  static async moduleStatus(): Promise<MitmModuleStatusList> {
    const res = await MitmApi.core().request('mitm.moduleStatus');
    return parseMitmModuleStatusList(res);
  }

  /** mitm.fetchModule {name?} -> re-fetches the module's remote files. */
  static async fetchModule(name: string): Promise<void> {
    const params: RpcParams = name !== ''
      ? new Params().set('name', name).build()
      : new Params().build();
    await MitmApi.core().request('mitm.fetchModule', params);
  }

  /** mitm.runScript {name} -> script logs + $done result. */
  static async runScript(name: string): Promise<MitmScriptOutput> {
    const res = await MitmApi.core().request('mitm.runScript',
      new Params().set('name', name).build(), 60000);
    return parseMitmScriptOutput(res);
  }

  /** mitm.exchanges {connection} -> the exchanges one connection made. */
  static async exchanges(connectionId: number): Promise<MitmExchangeList> {
    const res = await MitmApi.core().request('mitm.exchanges',
      new Params().set('connection', connectionId).build());
    return parseMitmExchangesResult(res);
  }

  /** mitm.query {filter, before?, limit?, since?, facets?, rateFrom?} -> one page, newest first. */
  static async query(filter: MitmFilter, limit: number = 64, before: number = -1,
    since: number = -1, facets: boolean = true): Promise<MitmQueryAnswer> {
    const p: Params = new Params().set('filter', filter.toJson());
    if (limit > 0) {
      p.set('limit', limit > 64 ? 64 : limit);
    }
    if (before >= 0) {
      p.set('before', before);
    }
    if (since >= 0) {
      p.set('since', since);
    }
    if (facets) {
      p.set('facets', true);
    }
    const res = await MitmApi.core().request('mitm.query', p.build());
    return parseMitmQueryAnswer(res);
  }

  /** mitm.exchange {id} -> the full exchange, or null when the capture dropped it. */
  static async exchange(id: number): Promise<MitmExchangeDetail | null> {
    const res = await MitmApi.core().request('mitm.exchange', new Params().set('id', id).build());
    return parseMitmExchangeResult(res);
  }

  /** mitm.body {id, response} -> the kept body (base64), or null. */
  static async body(id: number, response: boolean): Promise<MitmBody | null> {
    const res = await MitmApi.core().request('mitm.body',
      new Params().set('id', id).set('response', response).build(), 30000);
    return parseMitmBodyResult(res);
  }

  // ---- apply: write MitmPrefs over the active profile's `mitm` section ---

  /** The `mitm` section map a MitmPrefs stands for, as the patch value. */
  static mitmSectionOf(prefs: MitmPrefs): Record<string, Object> {
    const section: Record<string, Object> = {};
    section['enable'] = prefs.enable;
    section['hostname'] = prefs.hostname.slice();
    section['skip-server-cert-verify'] = prefs.skipServerCertVerify;
    section['auto-quic-block'] = prefs.autoQuicBlock;
    section['h2'] = prefs.h2;
    // Concord default for absent decrypt-tls is true; FlClash's
    // `decrypt-untrusted` toggle is the host's explicit choice here.
    section['decrypt-tls'] = prefs.decryptUntrusted;
    const modules: Object[] = [];
    for (const m of prefs.modules) {
      const spec: Record<string, Object> = {};
      spec['name'] = m.name;
      spec['path'] = m.path;
      spec['enabled'] = m.enabled;
      modules.push(spec);
    }
    section['modules'] = modules;
    return section;
  }

  /** The active profile file (AppStore's selected ProfileItem), or ''. */
  static activeProfilePath(): string {
    const store: AppStore = AppStore.get();
    for (const p of store.profiles) {
      if (p.id === store.selectedProfileId) {
        return p.path;
      }
    }
    return '';
  }

  private static selectionRecord(): Record<string, Object> {
    const out: Record<string, Object> = {};
    const general = AppStore.get().general;
    if (general !== null) {
      const keys: string[] = Object.keys(general.selections);
      for (const k of keys) {
        out[k] = general.selections[k];
      }
    }
    return out;
  }

  /**
   * Applies `prefs` as a compose recipe over the active profile:
   * config.apply {source: {compose: {compose: {source: {path}, patch: [{op:'merge', path:'/mitm', value: section}]},
   * selection, options: {mitmCapture}}}}.
   * Rejects (RpcError / Error('no profile selected')) — caller reverts its state.
   */
  static async applyPrefs(prefs: MitmPrefs): Promise<void> {
    const profilePath: string = MitmApi.activeProfilePath();
    if (profilePath === '') {
      throw new Error('no profile selected');
    }
    const source: RpcParams = new Params().set('path', profilePath).build();
    const patchEntry: RpcParams = new Params()
      .set('op', 'merge')
      .set('path', '/mitm')
      .set('value', MitmApi.mitmSectionOf(prefs))
      .build();
    const recipe: RpcParams = new Params()
      .set('source', source)
      .set('patch', [patchEntry])
      .build();
    const options: RpcParams = new Params().set('mitmCapture', prefs.capture).build();
    const setup: RpcParams = new Params()
      .set('compose', recipe)
      .set('selection', MitmApi.selectionRecord())
      .set('options', options)
      .build();
    const params: RpcParams = new Params()
      .set('source', new Params().set('compose', setup).build())
      .build();
    await MitmApi.core().request('config.apply', params, 30000);
  }

  /** Module enabled/disabled without touching its file. */
  static findModule(prefs: MitmPrefs, name: string): MitmModuleSpec | null {
    for (const m of prefs.modules) {
      if (m.name === name) {
        return m;
      }
    }
    return null;
  }
}
