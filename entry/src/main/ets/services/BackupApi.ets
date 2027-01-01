/**
 * Backup & restore (FlClash `views/backup_and_restore.dart`,
 * `common/dav_client.dart`, `common/webdav.dart`).
 *
 * Archive format: a zip (made with `@ohos.zlib`) holding
 *   manifest.json      — BackupManifest {schema, createdAt, appVersion, files}
 *   settings.json      — AppStore settings
 *   profiles.json      — AppStore profiles + selectedId
 *   profiles/<id>.yaml — profile files (optional)
 *   prefs.json         — SettingsStore prefs (theme, locale, …)   [option 'all']
 *   access-control.json— AccessPolicy                               [option 'all']
 *
 * Local delivery uses `@ohos.file.picker` (DocumentViewPicker save/select).
 * Remote delivery is a small WebDAV client on `@ohos.net.http`: OPTIONS
 * (ping), MKCOL `/<DAV_ROOT>`, PUT/GET `/<DAV_ROOT>/<fileName>`, PROPFIND
 * (existence probe), HTTP basic auth.
 *
 * Restore options: 'all' or 'profiles' (FlClash RestoreOption.all /
 * onlyProfiles). After a restore, profiles + settings are re-applied to the
 * in-memory AppStore, AccessPolicy is reloaded; SettingsStore prefs (theme /
 * locale) only take effect after the app restarts because SettingsStore has
 * no public reload API (owned by WS2).
 */
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { zlib } from '@kit.BasicServicesKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { AppStore } from './AppStore';
import { AccessPolicy } from './AccessPolicy';
import { AppSettings, ProfileItem } from './Models';
import {
  APP_VERSION,
  BACKUP_SCHEMA,
  BackupManifest,
  DAV_ROOT,
  DavConfig,
  OpResult,
  RestoreOption
} from './models/ToolsModels';

class PersistedProfiles {
  profiles: ProfileItem[] = [];
  selectedId: string = '';
}

class DavResponse {
  ok: boolean = false;
  status: number = 0;
  text: string = '';
  bytes: ArrayBuffer | null = null;
  error: string = '';
}

export class BackupApi {
  // ---- helpers ------------------------------------------------------------

  private static stamp(): string {
    const d: Date = new Date();
    const p = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    return `${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}-${p(d.getHours())}${p(d.getMinutes())}${p(d.getSeconds())}`;
  }

  /** Suggested archive file name (FlClash `getBackupFileName`). */
  static backupFileName(): string {
    return `flclash-backup-${BackupApi.stamp()}.zip`;
  }

  private static exists(path: string): boolean {
    try {
      return fs.accessSync(path);
    } catch (err) {
      return false;
    }
  }

  private static ensureDir(path: string): void {
    try {
      if (!fs.accessSync(path)) {
        fs.mkdirSync(path, true);
      }
    } catch (err) {
      // already exists
    }
  }

  private static removeTree(path: string): void {
    try {
      if (!fs.accessSync(path)) {
        return;
      }
      const st: fs.Stat = fs.statSync(path);
      if (st.isDirectory()) {
        const names: string[] = fs.listFileSync(path);
        for (let i = 0; i < names.length; i++) {
          BackupApi.removeTree(path + '/' + names[i]);
        }
        fs.rmdirSync(path);
      } else {
        fs.unlinkSync(path);
      }
    } catch (err) {
      // best effort cleanup
    }
  }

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

  private static writeText(path: string, text: string): void {
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
    fs.writeSync(file.fd, text);
    fs.closeSync(file);
  }

  private static readBytes(path: string): ArrayBuffer {
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const st: fs.Stat = fs.statSync(path);
    const buf: ArrayBuffer = new ArrayBuffer(st.size);
    if (st.size > 0) {
      fs.readSync(file.fd, buf);
    }
    fs.closeSync(file);
    return buf;
  }

  private static writeBytes(path: string, bytes: ArrayBuffer): void {
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
    if (bytes.byteLength > 0) {
      fs.writeSync(file.fd, bytes);
    }
    fs.closeSync(file);
  }

  private static copyFile(src: string, dst: string): void {
    const file = fs.openSync(src, fs.OpenMode.READ_ONLY);
    const st: fs.Stat = fs.statSync(src);
    const buf: ArrayBuffer = new ArrayBuffer(st.size);
    if (st.size > 0) {
      fs.readSync(file.fd, buf);
    }
    fs.closeSync(file);
    BackupApi.writeBytes(dst, buf);
  }

  private static errorText(err: Object): string {
    const e = err as BusinessError;
    if (e !== null && e !== undefined && e.message !== undefined) {
      return e.code !== undefined ? `${e.code}: ${e.message}` : e.message;
    }
    return String(err);
  }

  // ---- archive (zip) ------------------------------------------------------

  /** Files included in an archive for the given scope. */
  static listFiles(filesDir: string, option: RestoreOption): BackupManifest {
    const manifest: BackupManifest = new BackupManifest();
    manifest.createdAt = Date.now();
    manifest.appVersion = APP_VERSION;
    const candidates: string[] = option === 'all'
      ? ['settings.json', 'profiles.json', 'prefs.json', 'access-control.json']
      : ['profiles.json'];
    for (let i = 0; i < candidates.length; i++) {
      if (BackupApi.exists(filesDir + '/' + candidates[i])) {
        manifest.files.push(candidates[i]);
      }
    }
    if (BackupApi.exists(filesDir + '/profiles')) {
      manifest.files.push('profiles/');
    }
    return manifest;
  }

  /**
   * Builds a zip archive in filesDir and returns its path
   * (`<filesDir>/backup-tmp-<stamp>.zip`). Caller deletes it afterwards.
   * Throws on failure.
   */
  static async createArchive(filesDir: string, option: RestoreOption = 'all'): Promise<string> {
    if (filesDir === '') {
      throw new Error('filesDir not initialized');
    }
    const id: string = Date.now().toString();
    const stageDir: string = filesDir + '/backup-stage-' + id;
    const zipPath: string = filesDir + '/backup-tmp-' + id + '.zip';
    BackupApi.removeTree(stageDir);
    BackupApi.ensureDir(stageDir);
    const manifest: BackupManifest = BackupApi.listFiles(filesDir, option);
    BackupApi.writeText(stageDir + '/manifest.json', JSON.stringify(manifest));
    for (let i = 0; i < manifest.files.length; i++) {
      const rel: string = manifest.files[i];
      if (rel === 'profiles/') {
        const srcDir: string = filesDir + '/profiles';
        const dstDir: string = stageDir + '/profiles';
        BackupApi.ensureDir(dstDir);
        const names: string[] = fs.listFileSync(srcDir);
        for (let j = 0; j < names.length; j++) {
          const src: string = srcDir + '/' + names[j];
          try {
            if (!fs.statSync(src).isDirectory()) {
              BackupApi.copyFile(src, dstDir + '/' + names[j]);
            }
          } catch (err) {
            // skip unreadable entry
          }
        }
      } else {
        BackupApi.copyFile(filesDir + '/' + rel, stageDir + '/' + rel);
      }
    }
    try {
      await zlib.compressFile(stageDir, zipPath, {});
    } finally {
      BackupApi.removeTree(stageDir);
    }
    if (!BackupApi.exists(zipPath)) {
      throw new Error('zlib produced no archive');
    }
    return zipPath;
  }

  /**
   * Restores an archive into filesDir. option 'profiles' only replaces
   * profiles.json + profiles/*; 'all' also restores settings.json,
   * prefs.json and access-control.json.
   */
  static async restoreArchive(zipPath: string, filesDir: string, option: RestoreOption): Promise<OpResult> {
    if (filesDir === '') {
      return OpResult.failure('filesDir not initialized');
    }
    const id: string = Date.now().toString();
    const extractDir: string = filesDir + '/backup-extract-' + id;
    BackupApi.removeTree(extractDir);
    BackupApi.ensureDir(extractDir);
    try {
      await zlib.decompressFile(zipPath, extractDir, {});
      const manifestText: string = BackupApi.readText(extractDir + '/manifest.json');
      if (manifestText === '') {
        return OpResult.failure('invalid archive: manifest.json missing');
      }
      const manifest = JSON.parse(manifestText) as BackupManifest;
      if (manifest.schema !== BACKUP_SCHEMA) {
        return OpResult.failure(`unsupported archive schema: ${manifest.schema}`);
      }
      const wanted: string[] = option === 'all'
        ? ['settings.json', 'profiles.json', 'prefs.json', 'access-control.json']
        : ['profiles.json'];
      for (let i = 0; i < wanted.length; i++) {
        const name: string = wanted[i];
        const src: string = extractDir + '/' + name;
        if (BackupApi.exists(src)) {
          BackupApi.copyFile(src, filesDir + '/' + name);
        }
      }
      if (BackupApi.exists(extractDir + '/profiles')) {
        const names: string[] = fs.listFileSync(extractDir + '/profiles');
        if (names.length > 0) {
          const dstDir: string = filesDir + '/profiles';
          BackupApi.ensureDir(dstDir);
          for (let j = 0; j < names.length; j++) {
            BackupApi.copyFile(extractDir + '/profiles/' + names[j], dstDir + '/' + names[j]);
          }
        }
      }
      BackupApi.applyRestored(option);
      return OpResult.success(option === 'all' ? 'restored (settings/prefs fully after restart)' : 'restored profiles');
    } catch (err) {
      return OpResult.failure(BackupApi.errorText(err));
    } finally {
      BackupApi.removeTree(extractDir);
    }
  }

  /** Re-applies restored files to the in-memory stores of this process. */
  private static applyRestored(option: RestoreOption): void {
    const store: AppStore = AppStore.get();
    const filesDir: string = store.filesDir;
    if (filesDir === '') {
      return;
    }
    const profilesText: string = BackupApi.readText(filesDir + '/profiles.json');
    if (profilesText !== '') {
      try {
        const parsed = JSON.parse(profilesText) as PersistedProfiles;
        if (parsed !== null && typeof parsed === 'object' && Array.isArray(parsed.profiles)) {
          store.profiles = parsed.profiles;
          store.selectedProfileId = parsed.selectedId !== undefined ? parsed.selectedId : '';
        }
      } catch (err) {
        // keep current profiles in memory
      }
    }
    if (option === 'all') {
      const settingsText: string = BackupApi.readText(filesDir + '/settings.json');
      if (settingsText !== '') {
        try {
          const parsed = JSON.parse(settingsText) as AppSettings;
          if (parsed !== null && typeof parsed === 'object' && parsed.mixedPort !== undefined) {
            store.updateSettings(parsed);
          }
        } catch (err) {
          // keep current settings
        }
      }
      AccessPolicy.get().reload();
    }
    store.notify();
  }

  // ---- local delivery (DocumentViewPicker) --------------------------------

  /** Builds an archive and lets the user save it via the system document picker. */
  static async exportLocal(context: common.Context, filesDir: string): Promise<OpResult> {
    let zipPath: string = '';
    try {
      zipPath = await BackupApi.createArchive(filesDir, 'all');
    } catch (err) {
      return OpResult.failure(BackupApi.errorText(err));
    }
    try {
      const docPicker = new picker.DocumentViewPicker(context);
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [BackupApi.backupFileName()];
      const uris: string[] = await docPicker.save(options);
      if (uris.length === 0) {
        return OpResult.failure('cancelled');
      }
      const bytes: ArrayBuffer = BackupApi.readBytes(zipPath);
      const dst = fs.openSync(uris[0], fs.OpenMode.READ_WRITE);
      if (bytes.byteLength > 0) {
        fs.writeSync(dst.fd, bytes);
      }
      fs.closeSync(dst);
      return OpResult.success('backup saved');
    } catch (err) {
      return OpResult.failure(BackupApi.errorText(err));
    } finally {
      if (zipPath !== '') {
        BackupApi.removeTree(zipPath);
      }
    }
  }

  /** Lets the user pick a backup zip and restores it with the chosen option. */
  static async importLocal(context: common.Context, filesDir: string, option: RestoreOption): Promise<OpResult> {
    try {
      const docPicker = new picker.DocumentViewPicker(context);
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const uris: string[] = await docPicker.select(options);
      if (uris.length === 0) {
        return OpResult.failure('cancelled');
      }
      const localZip: string = filesDir + '/backup-import-' + Date.now().toString() + '.zip';
      try {
        const st: fs.Stat = fs.statSync(uris[0]);
        const src = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
        const buf: ArrayBuffer = new ArrayBuffer(st.size);
        if (st.size > 0) {
          fs.readSync(src.fd, buf);
        }
        fs.closeSync(src);
        BackupApi.writeBytes(localZip, buf);
        return await BackupApi.restoreArchive(localZip, filesDir, option);
      } finally {
        BackupApi.removeTree(localZip);
      }
    } catch (err) {
      return OpResult.failure(BackupApi.errorText(err));
    }
  }

  // ---- WebDAV -------------------------------------------------------------

  static davRoot(): string {
    return '/' + DAV_ROOT;
  }

  static davFilePath(cfg: DavConfig): string {
    return '/' + DAV_ROOT + '/' + encodeURIComponent(cfg.fileName.trim());
  }

  /** Builds an archive, ensures the remote folder exists and PUTs the zip. */
  static async webdavBackup(filesDir: string, cfg: DavConfig): Promise<OpResult> {
    let zipPath: string = '';
    let client: DavClient | null = null;
    try {
      zipPath = await BackupApi.createArchive(filesDir, 'all');
      client = new DavClient(cfg);
      const mk: OpResult = await client.mkcol(BackupApi.davRoot());
      if (!mk.ok) {
        return mk;
      }
      const bytes: ArrayBuffer = BackupApi.readBytes(zipPath);
      if (bytes.byteLength === 0) {
        return OpResult.failure('Empty backup');
      }
      const snapshot = cfg.clone();
      snapshot.fileName = cfg.fileName.trim().replace(/\.zip$/i, '') + '-' + Date.now().toString() + '.zip';
      return await client.put(BackupApi.davFilePath(snapshot), bytes);
    } catch (err) {
      return OpResult.failure(BackupApi.errorText(err));
    } finally {
      if (zipPath !== '') {
        BackupApi.removeTree(zipPath);
      }
    }
  }

  /** GETs the remote zip, restores it with the chosen option. */
  static async webdavRestore(filesDir: string, cfg: DavConfig, option: RestoreOption): Promise<OpResult> {
    let localZip: string = '';
    try {
      const client: DavClient = new DavClient(cfg);
      const res: DavResponse = await client.getBytes(BackupApi.davFilePath(cfg));
      if (!res.ok || res.bytes === null) {
        return OpResult.failure(res.error !== '' ? res.error : `WebDAV GET failed (${res.status})`);
      }
      localZip = filesDir + '/backup-dav-' + Date.now().toString() + '.zip';
      BackupApi.writeBytes(localZip, res.bytes);
      return await BackupApi.restoreArchive(localZip, filesDir, option);
    } catch (err) {
      return OpResult.failure(BackupApi.errorText(err));
    } finally {
      if (localZip !== '') {
        BackupApi.removeTree(localZip);
      }
    }
  }

  /** Tests the WebDAV endpoint (OPTIONS / and PROPFIND on the backup root). */
  static async webdavPing(cfg: DavConfig): Promise<OpResult> {
    const client: DavClient = new DavClient(cfg);
    return await client.ping();
  }

  /** Clears cached / temp archive files (developer page "prune cache"). */
  static pruneCache(filesDir: string): void {
    try {
      const names: string[] = fs.listFileSync(filesDir);
      for (let i = 0; i < names.length; i++) {
        const n: string = names[i];
        if (n.indexOf('backup-tmp-') === 0 || n.indexOf('backup-stage-') === 0
          || n.indexOf('backup-extract-') === 0 || n.indexOf('backup-import-') === 0
          || n.indexOf('backup-dav-') === 0) {
          BackupApi.removeTree(filesDir + '/' + n);
        }
      }
    } catch (err) {
      // best effort
    }
  }
}

/**
 * Minimal WebDAV client (port of `common/webdav.dart` DAVTransport on
 * @ohos.net.http): basic auth, OPTIONS / MKCOL / PUT / GET / PROPFIND.
 * Custom methods (MKCOL, PROPFIND) are passed as strings through the
 * RequestMethod-typed option.
 */
export class DavClient {
  private cfg: DavConfig;
  private base: string;

  constructor(cfg: DavConfig) {
    this.cfg = cfg.clone();
    this.base = this.cfg.url.trim();
    while (this.base.length > 0 && this.base.charAt(this.base.length - 1) === '/') {
      this.base = this.base.substring(0, this.base.length - 1);
    }
  }

  private authHeader(): string {
    try {
      const helper = new util.Base64Helper();
      const raw: Uint8Array = new util.TextEncoder().encodeInto(this.cfg.username + ':' + this.cfg.password);
      return 'Basic ' + helper.encodeToStringSync(raw);
    } catch (err) {
      return '';
    }
  }

  private urlFor(path: string, collection: boolean = false): string {
    let p: string = path.trim();
    while (p.length > 0 && p.charAt(0) === '/') {
      p = p.substring(1);
    }
    while (p.length > 0 && p.charAt(p.length - 1) === '/') {
      p = p.substring(0, p.length - 1);
    }
    const url: string = p === '' ? this.base : this.base + '/' + p;
    return collection ? url + '/' : url;
  }

  private async send(method: string, url: string, body: ArrayBuffer | null,
    extra: Record<string, string>, expectArrayBuffer: boolean): Promise<DavResponse> {
    const out: DavResponse = new DavResponse();
    const request = http.createHttp();
    const headers: Record<string, string> = {
      'Authorization': this.authHeader(),
      'User-Agent': 'FlClash-HarmonyOS/' + APP_VERSION
    };
    const extraKeys: string[] = Object.keys(extra);
    for (let i = 0; i < extraKeys.length; i++) {
      headers[extraKeys[i]] = extra[extraKeys[i]];
    }
    try {
      const m: string = method;
      const options: http.HttpRequestOptions = {
        method: m as http.RequestMethod,
        header: headers,
        expectDataType: expectArrayBuffer ? http.HttpDataType.ARRAY_BUFFER : http.HttpDataType.STRING,
        connectTimeout: 8000,
        readTimeout: 60000
      };
      if (body !== null) {
        options.extraData = body;
      }
      const response: http.HttpResponse = await request.request(url, options);
      out.status = response.responseCode as number;
      if (expectArrayBuffer) {
        out.bytes = response.result instanceof ArrayBuffer ? response.result as ArrayBuffer : null;
      } else {
        out.text = typeof response.result === 'string' ? response.result as string : '';
      }
    } catch (err) {
      const e = err as BusinessError;
      out.error = e.message !== undefined ? `${e.code}: ${e.message}` : 'network error';
    } finally {
      request.destroy();
    }
    return out;
  }

  private accept(res: DavResponse, codes: number[]): boolean {
    if (res.error !== '') {
      return false;
    }
    return codes.indexOf(res.status) >= 0;
  }

  /** OPTIONS on the base endpoint. */
  async options(): Promise<DavResponse> {
    return await this.send('OPTIONS', this.urlFor('/', true), null, {}, false);
  }

  /** Ping: OPTIONS / must be 200/204 (dav_client.dart `ping`). */
  async ping(): Promise<OpResult> {
    const res: DavResponse = await this.options();
    if (this.accept(res, [200, 204])) {
      return OpResult.success('connected');
    }
    return OpResult.failure(res.error !== '' ? res.error : `HTTP ${res.status}`);
  }

  /** MKCOL collection (405 = already exists, accepted like dav_client.dart). */
  async mkcol(path: string): Promise<OpResult> {
    const res: DavResponse = await this.send('MKCOL', this.urlFor(path, true), null, {}, false);
    if (this.accept(res, [200, 201, 204, 405])) {
      return OpResult.success('');
    }
    return OpResult.failure(res.error !== '' ? res.error : `MKCOL ${path} → HTTP ${res.status}`);
  }

  /** PUT bytes to path. */
  async put(path: string, bytes: ArrayBuffer): Promise<OpResult> {
    const res: DavResponse = await this.send('PUT', this.urlFor(path, false), bytes,
      { 'Content-Type': 'application/octet-stream' }, false);
    if (this.accept(res, [200, 201, 204])) {
      return OpResult.success('');
    }
    return OpResult.failure(res.error !== '' ? res.error : `PUT ${path} → HTTP ${res.status}`);
  }

  /** GET bytes of path. */
  async getBytes(path: string): Promise<DavResponse> {
    return await this.send('GET', this.urlFor(path, false), null, {}, true);
  }

  async archives(): Promise<string[]> {
    const res = await this.send('PROPFIND', this.urlFor(BackupApi.davRoot(), true), null,
      { 'Depth': '1' }, false);
    if (!this.accept(res, [200, 207])) {
      throw new Error(res.error || 'PROPFIND ' + res.status.toString());
    }
    const href = /<(?:[\w.-]+:)?href\b[^>]*>([^<]+)<\//gi;
    const names: string[] = [];
    let match = href.exec(res.text);
    while (match !== null) {
      const raw = match[1].trim().split('/').pop() ?? '';
      try {
        const name = decodeURIComponent(raw.replace(/&amp;/g, '&'));
        if (/^[^/\\]+\.zip$/i.test(name) && !names.includes(name)) {
          names.push(name);
        }
      } catch (err) {
        // Ignore individual invalid hrefs. Never follow server-provided URLs.
      }
      match = href.exec(res.text);
    }
    return names.sort().reverse();
  }

  /** PROPFIND depth 0 on path (207/200 when the resource exists). */
  async propfind(path: string): Promise<boolean> {
    const res: DavResponse = await this.send('PROPFIND', this.urlFor(path, path === '/' || path.endsWith('/')),
      null, { 'Depth': '0' }, false);
    return this.accept(res, [200, 207]);
  }
}
