/**
 * Access control policy store (FlClash `views/access.dart` +
 * `models/config.dart AccessControlProps`).
 *
 * Persisted separately from AppStore/SettingsStore in
 * `filesDir/access-control.json` so both the UI process and the VPN extension
 * process can read the same policy:
 *   AccessPolicy.get().init(filesDir)        // idempotent per filesDir
 *   AccessPolicy.get().vpnPolicy()           // {trustedApplications? | blockedApplications?}
 *   AccessPolicy.get().trustedApps() / blockedApps()
 *
 * Mapping to HarmonyOS `VpnConfig` (@ohos.net.vpnExtension):
 *   mode 'acceptSelected' (whitelist) → trustedApplications = acceptList
 *   mode 'rejectSelected' (blacklist) → blockedApplications = rejectList
 * The two VpnConfig fields are mutually exclusive; an off policy or an empty
 * list yields an empty policy (both fields absent) so the VPN proxies all apps.
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import {
  AccessControlConfig,
  MAX_VPN_APP_LIST,
  VpnPolicy
} from './models/ToolsModels';

export type AccessPolicyListener = (config: AccessControlConfig) => void;

export class AccessPolicy {
  private static instance: AccessPolicy | null = null;

  static get(): AccessPolicy {
    if (AccessPolicy.instance === null) {
      AccessPolicy.instance = new AccessPolicy();
    }
    return AccessPolicy.instance;
  }

  private filesDir: string = '';
  private loaded: boolean = false;
  private config: AccessControlConfig = new AccessControlConfig();
  private listeners: AccessPolicyListener[] = [];

  /** Binds the store to a files dir and loads access-control.json (once per dir). */
  init(filesDir: string): void {
    if (filesDir === '' || (this.loaded && this.filesDir === filesDir)) {
      return;
    }
    this.filesDir = filesDir;
    this.load();
  }

  isReady(): boolean {
    return this.loaded;
  }

  /** Re-reads access-control.json (used after a backup restore). */
  reload(): void {
    if (this.filesDir === '') {
      return;
    }
    this.load();
    this.notify();
  }

  path(): string {
    return this.filesDir + '/access-control.json';
  }

  private load(): void {
    this.config = new AccessControlConfig();
    try {
      if (this.filesDir !== '' && fs.accessSync(this.path())) {
        const text: string = fs.readTextSync(this.path());
        const parsed = JSON.parse(text) as AccessControlConfig;
        if (parsed !== null && typeof parsed === 'object') {
          this.config.enable = parsed.enable === true;
          this.config.mode = parsed.mode === 'acceptSelected' ? 'acceptSelected' : 'rejectSelected';
          this.config.acceptList = this.stringArray(parsed.acceptList);
          this.config.rejectList = this.stringArray(parsed.rejectList);
          this.config.sort = parsed.sort === 'name' || parsed.sort === 'time' ? parsed.sort : 'none';
          this.config.filterSystemApp = parsed.filterSystemApp !== false;
          this.config.filterNonInternetApp = parsed.filterNonInternetApp !== false;
        }
      }
    } catch (err) {
      // corrupt file: fall back to defaults (disabled)
      this.config = new AccessControlConfig();
    }
    this.loaded = true;
  }

  private stringArray(value: string[] | undefined): string[] {
    if (!Array.isArray(value)) {
      return [];
    }
    const out: string[] = [];
    for (let i = 0; i < value.length; i++) {
      const v = value[i];
      if (typeof v === 'string' && v !== '' && out.indexOf(v) < 0) {
        out.push(v);
      }
    }
    return out;
  }

  private save(): void {
    if (this.filesDir === '') {
      return;
    }
    try {
      const file = fs.openSync(this.path(), fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      fs.writeSync(file.fd, JSON.stringify(this.config));
      fs.closeSync(file);
    } catch (err) {
      // best effort; policy stays in memory
    }
  }

  private notify(): void {
    const snapshot: AccessControlConfig = this.config.clone();
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i](snapshot);
    }
  }

  subscribe(listener: AccessPolicyListener): () => void {
    this.listeners.push(listener);
    return () => {
      const idx: number = this.listeners.indexOf(listener);
      if (idx >= 0) {
        this.listeners.splice(idx, 1);
      }
    };
  }

  /** Current saved policy as a detached copy. */
  current(): AccessControlConfig {
    return this.config.clone();
  }

  /** Replaces the saved policy (normalized) and notifies listeners. */
  update(next: AccessControlConfig): void {
    const clean: AccessControlConfig = next.clone();
    clean.mode = clean.mode === 'acceptSelected' ? 'acceptSelected' : 'rejectSelected';
    if (clean.sort !== 'name' && clean.sort !== 'time') {
      clean.sort = 'none';
    }
    clean.acceptList = this.limit(clean.acceptList);
    clean.rejectList = this.limit(clean.rejectList);
    this.config = clean;
    this.save();
    this.notify();
  }

  setEnabled(enable: boolean): void {
    const next: AccessControlConfig = this.config.clone();
    next.enable = enable;
    this.update(next);
  }

  private limit(list: string[]): string[] {
    const out: string[] = [];
    for (let i = 0; i < list.length; i++) {
      const n: string = list[i].trim();
      if (n !== '' && out.indexOf(n) < 0 && out.length < MAX_VPN_APP_LIST) {
        out.push(n);
      }
    }
    return out;
  }

  /**
   * Whitelist entries the VPN should proxy: only when access control is
   * enabled and mode is 'acceptSelected'. Empty otherwise.
   */
  trustedApps(): string[] {
    if (this.config.enable && this.config.mode === 'acceptSelected') {
      return this.limit(this.config.acceptList);
    }
    return [];
  }

  /**
   * Blacklist entries the VPN should bypass: only when access control is
   * enabled and mode is 'rejectSelected'. Empty otherwise.
   */
  blockedApps(): string[] {
    if (this.config.enable && this.config.mode === 'rejectSelected') {
      return this.limit(this.config.rejectList);
    }
    return [];
  }

  /**
   * VpnExtension hook payload. Integration merges the fields into VpnConfig:
   *   const policy = AccessPolicy.get().vpnPolicy();
   *   if (policy.trustedApplications) cfg.trustedApplications = policy.trustedApplications;
   *   else if (policy.blockedApplications) cfg.blockedApplications = policy.blockedApplications;
   * An empty policy has neither field set.
   */
  vpnPolicy(): VpnPolicy {
    const policy: VpnPolicy = new VpnPolicy();
    const trusted: string[] = this.trustedApps();
    if (trusted.length > 0) {
      policy.trustedApplications = trusted;
      return policy;
    }
    const blocked: string[] = this.blockedApps();
    if (blocked.length > 0) {
      policy.blockedApplications = blocked;
    }
    return policy;
  }

  /** JSON text of vpnPolicy() for cross-process hand-off (extension process). */
  policyJson(): string {
    return JSON.stringify(this.vpnPolicy());
  }
}
