/**
 * DTOs + constants for WS9: Tools hub, access control (per-app VPN),
 * backup & restore (local zip / WebDAV), about, disclaimer, developer page,
 * check update. Pure data (no HarmonyOS imports) so it can be unit tested.
 */

/** App version shown on About / used for the semver comparison (AppScope/app.json5). */
export const APP_VERSION: string = '0.9.8-pre.1+2';
export const APP_NAME: string = 'FlClash';
/** FlClash upstream repository (common/constant.dart `repository`). */
export const UPSTREAM_REPO: string = 'concord-net/FlClash';
export const CORE_REPO: string = 'concord-net/concord';
/** Bump when the disclaimer terms change: stored as `acceptedDisclaimerVersion`. */
export const DISCLAIMER_VERSION: number = 1;
/** Local archive schema marker written to manifest.json inside the zip. */
export const BACKUP_SCHEMA: string = 'flclash-hos-backup/1';
/** WebDAV root folder name (dav_client.dart `root = '/$appName'`). */
export const DAV_ROOT: string = 'FlClash';
export const DEFAULT_DAV_FILE: string = 'flclash_backup.zip';
/** VpnConfig trustedApplications / blockedApplications max entries (API 23+: 256). */
export const MAX_VPN_APP_LIST: number = 256;

/** Pref keys (SettingsStore, filesDir/prefs.json). */
export const PREF_DEVELOPER_MODE: string = 'developerMode';
export const PREF_ACCEPTED_DISCLAIMER: string = 'acceptedDisclaimerVersion';
export const PREF_AUTO_CHECK_UPDATE: string = 'autoCheckUpdate';
export const PREF_UPDATE_CHANNEL: string = 'updateChannel';
export const PREF_RESTORE_STRATEGY: string = 'restoreStrategy';
export const PREF_DAV_CONFIG: string = 'dav.config';

export type AccessSort = 'none' | 'name' | 'time';

/**
 * Access control draft/saved model (mirrors FlClash `AccessControlProps`).
 *  - mode 'acceptSelected' (whitelist): only apps in `acceptList` use the VPN
 *    → VpnConfig.trustedApplications
 *  - mode 'rejectSelected' (blacklist): apps in `rejectList` bypass the VPN
 *    → VpnConfig.blockedApplications
 */
export class AccessControlConfig {
  enable: boolean = false;
  mode: string = 'rejectSelected';
  acceptList: string[] = [];
  rejectList: string[] = [];
  sort: string = 'none';
  filterSystemApp: boolean = true;
  filterNonInternetApp: boolean = true;

  clone(): AccessControlConfig {
    const c: AccessControlConfig = new AccessControlConfig();
    c.enable = this.enable;
    c.mode = this.mode;
    c.acceptList = this.acceptList.slice();
    c.rejectList = this.rejectList.slice();
    c.sort = this.sort;
    c.filterSystemApp = this.filterSystemApp;
    c.filterNonInternetApp = this.filterNonInternetApp;
    return c;
  }

  currentList(): string[] {
    return this.mode === 'acceptSelected' ? this.acceptList.slice() : this.rejectList.slice();
  }

  setCurrentList(names: string[]): void {
    const unique: string[] = [];
    for (let i = 0; i < names.length; i++) {
      const n: string = names[i].trim();
      if (n !== '' && unique.indexOf(n) < 0) {
        unique.push(n);
      }
    }
    if (this.mode === 'acceptSelected') {
      this.acceptList = unique;
    } else {
      this.rejectList = unique;
    }
  }

  hasInCurrent(name: string): boolean {
    return this.mode === 'acceptSelected'
      ? this.acceptList.indexOf(name) >= 0
      : this.rejectList.indexOf(name) >= 0;
  }
}

/**
 * The VpnExtension hook payload (integration merges it into VpnConfig):
 *   trustedApplications  — only these bundle names are proxied (whitelist)
 *   blockedApplications  — these bundle names bypass the VPN (blacklist)
 * The two fields are mutually exclusive (VpnConfig doc): a policy carries at
 * most one of them, and an off/empty policy carries neither.
 */
export class VpnPolicy {
  trustedApplications?: string[];
  blockedApplications?: string[];

  isEmpty(): boolean {
    const t: string[] | undefined = this.trustedApplications;
    const b: string[] | undefined = this.blockedApplications;
    return (t === undefined || t.length === 0) && (b === undefined || b.length === 0);
  }
}

/** One installed app (or a manually added bundle name) in the access picker. */
export class AppEntry {
  bundleName: string = '';
  label: string = '';
  systemApp: boolean = false;

  constructor(bundleName: string, label: string, systemApp: boolean = false) {
    this.bundleName = bundleName;
    this.label = label !== '' ? label : bundleName;
    this.systemApp = systemApp;
  }

  /** Avatar initial (icons need the target app's resource manager — not available for other bundles). */
  initial(): string {
    const src: string = this.label.trim() !== '' ? this.label.trim() : this.bundleName;
    return src.length > 0 ? src.substring(0, 1).toUpperCase() : '?';
  }

  /** Stable avatar tint derived from the bundle name. */
  hue(): number {
    let h: number = 0;
    for (let i = 0; i < this.bundleName.length; i++) {
      h = (h * 31 + this.bundleName.charCodeAt(i)) % 360;
    }
    return h;
  }
}

export class AppListResult {
  apps: AppEntry[] = [];
  /** True when listing installed bundles was refused (permission 201). */
  permissionDenied: boolean = false;
  /** Human readable failure reason (empty when ok). */
  message: string = '';
}

export class BackupManifest {
  schema: string = BACKUP_SCHEMA;
  createdAt: number = 0;
  appVersion: string = APP_VERSION;
  files: string[] = [];
}

/** Result of a backup / restore / WebDAV operation. */
export class OpResult {
  ok: boolean = false;
  message: string = '';

  static success(message: string = ''): OpResult {
    const r: OpResult = new OpResult();
    r.ok = true;
    r.message = message;
    return r;
  }

  static failure(message: string): OpResult {
    const r: OpResult = new OpResult();
    r.ok = false;
    r.message = message;
    return r;
  }
}

/** WebDAV connection settings (FlClash `DAVProps`: uri/user/password/fileName). */
export class DavConfig {
  url: string = '';
  username: string = '';
  password: string = '';
  /** File name inside `/<DAV_ROOT>/` (default flclash_backup.zip). */
  fileName: string = DEFAULT_DAV_FILE;

  isValid(): boolean {
    const u: string = this.url.trim().toLowerCase();
    return (u.indexOf('http://') === 0 || u.indexOf('https://') === 0) && u.length > 10
      && this.username !== '' && this.password !== '' && this.fileName.trim() !== '';
  }

  clone(): DavConfig {
    const c: DavConfig = new DavConfig();
    c.url = this.url;
    c.username = this.username;
    c.password = this.password;
    c.fileName = this.fileName;
    return c;
  }
}

export type RestoreOption = 'all' | 'profiles';

export class GitHubRelease {
  tagName: string = '';
  name: string = '';
  body: string = '';
  htmlUrl: string = '';
  publishedAt: string = '';
  prerelease: boolean = false;
}

export class UpdateCheckResult {
  ok: boolean = false;
  currentVersion: string = APP_VERSION;
  latestVersion: string = '';
  hasUpdate: boolean = false;
  release: GitHubRelease | null = null;
  error: string = '';
}

export class Semver {
  major: number = 0;
  minor: number = 0;
  patch: number = 0;

  static parse(input: string): Semver | null {
    let s: string = input.trim();
    if (s.indexOf('v') === 0 || s.indexOf('V') === 0) {
      s = s.substring(1);
    }
    // strip prerelease / build metadata
    const dash: number = s.indexOf('-');
    if (dash >= 0) {
      s = s.substring(0, dash);
    }
    const plus: number = s.indexOf('+');
    if (plus >= 0) {
      s = s.substring(0, plus);
    }
    const parts: string[] = s.split('.');
    if (parts.length < 2 || parts.length > 3) {
      return null;
    }
    const nums: number[] = [];
    for (let i = 0; i < parts.length; i++) {
      const p: string = parts[i];
      if (p === '' || !/^\d+$/.test(p)) {
        return null;
      }
      nums.push(Number(p));
    }
    const v: Semver = new Semver();
    v.major = nums[0];
    v.minor = nums[1];
    v.patch = nums.length > 2 ? nums[2] : 0;
    return v;
  }

  /** > 0 when this > other. */
  compare(other: Semver): number {
    if (this.major !== other.major) {
      return this.major - other.major;
    }
    if (this.minor !== other.minor) {
      return this.minor - other.minor;
    }
    return this.patch - other.patch;
  }
}

/** True when `latest` is a strictly newer semver than `current`. */
export function isNewerVersion(latest: string, current: string): boolean {
  const a: Semver | null = Semver.parse(latest);
  const b: Semver | null = Semver.parse(current);
  if (a === null || b === null) {
    return false;
  }
  return a.compare(b) > 0;
}

/** Valid HarmonyOS bundle name: dot-separated identifiers, e.g. com.example.app. */
export function isBundleName(text: string): boolean {
  return /^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$/.test(text.trim());
}

/** Splits a pasted text into valid bundle names (FlClash `_parsePackageNames`). */
export function parseBundleNames(text: string): string[] {
  const out: string[] = [];
  const lines: string[] = text.split('\n');
  for (let i = 0; i < lines.length; i++) {
    const name: string = lines[i].trim();
    if (isBundleName(name) && out.indexOf(name) < 0) {
      out.push(name);
    }
  }
  return out;
}
