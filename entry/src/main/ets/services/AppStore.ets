/**
 * Reactive application store shared by all pages.
 *
 * Holds every piece of UI state, persists settings/profiles into the app's
 * files dir and subscribes to ConcordCore notifications. Pages implement a
 * tiny observer (`store.subscribe(() => this.sync())`).
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { ConcordCore } from './ConcordCore';
import {
  AppSettings,
  ConnectionItem,
  CoreState,
  GeneralState,
  LogItem,
  ProfileItem,
  ProxyGroup,
  RuleItem,
  TrafficSample
} from './Models';

export const MAX_LOGS: number = 500;
export const MAX_CONNECTIONS: number = 300;

class PersistedProfiles {
  profiles: ProfileItem[] = [];
  selectedId: string = '';
}

class PersistedSettings {
  settings: AppSettings = {
    tunEnabled: true,
    dnsServer: '223.5.5.5',
    mixedPort: 7890,
    themeMode: 'system',
    language: 'zh_CN',
    mtu: 9000,
    ipv4Address: '172.19.0.1',
    ipv6Enabled: true
  };
}

export type StoreListener = () => void;

export class AppStore {
  private static instance: AppStore | null = null;

  static get(): AppStore {
    if (AppStore.instance === null) {
      AppStore.instance = new AppStore();
    }
    return AppStore.instance;
  }

  readonly core: ConcordCore = ConcordCore.get();
  filesDir: string = '';
  coreState: CoreState = 'disconnected';
  coreDetail: string = '';
  profiles: ProfileItem[] = [];
  selectedProfileId: string = '';
  groups: ProxyGroup[] = [];
  selectedGroupName: string = '';
  rules: RuleItem[] = [];
  ruleFilter: string = '';
  connections: ConnectionItem[] = [];
  logs: LogItem[] = [];
  traffic: TrafficSample = { up: 0, down: 0, ts: 0 };
  trafficHistoryUp: number[] = [];
  trafficHistoryDown: number[] = [];
  settings: AppSettings = new PersistedSettings().settings;
  general: GeneralState | null = null;
  vpnActive: boolean = false;
  initDone: boolean = false;
  private listeners: StoreListener[] = [];
  private logSeen: number = 0;

  subscribe(listener: StoreListener): () => void {
    this.listeners.push(listener);
    return () => {
      const idx = this.listeners.indexOf(listener);
      if (idx >= 0) {
        this.listeners.splice(idx, 1);
      }
    };
  }

  notify(): void {
    for (const listener of this.listeners) {
      listener();
    }
  }

  /** Called once from EntryAbility once filesDir is known. */
  async init(filesDir: string): Promise<void> {
    if (this.initDone) {
      return;
    }
    this.initDone = true;
    this.filesDir = filesDir;
    this.loadPersisted();
    this.core.onState((state: CoreState, detail: string) => {
      this.coreState = state;
      this.coreDetail = detail;
      this.notify();
      if (state === 'connected') {
        this.refreshAll();
      }
    });
    this.core.onLog((log: LogItem) => {
      this.logs.unshift(log);
      this.logSeen++;
      if (this.logs.length > MAX_LOGS) {
        this.logs.splice(MAX_LOGS);
      }
      this.notify();
    });
    this.core.onTraffic((sample: TrafficSample) => {
      this.traffic = sample;
      this.trafficHistoryUp.push(sample.up);
      this.trafficHistoryDown.push(sample.down);
      if (this.trafficHistoryUp.length > 60) {
        this.trafficHistoryUp.splice(0, this.trafficHistoryUp.length - 60);
        this.trafficHistoryDown.splice(0, this.trafficHistoryDown.length - 60);
      }
      this.notify();
    });
    this.core.onProxies((groups: ProxyGroup[]) => {
      this.groups = groups;
      if (this.selectedGroupName === '' && groups.length > 0) {
        this.selectedGroupName = groups[0].name;
      }
      this.notify();
    });
    this.core.onConnections((items: ConnectionItem[], reset: boolean) => {
      if (reset) {
        this.connections = items;
      } else {
        for (const item of items) {
          const existing = this.connections.findIndex((c: ConnectionItem) => c.id === item.id);
          if (item.type === 'close') {
            if (existing >= 0) {
              this.connections.splice(existing, 1);
            }
          } else if (existing >= 0) {
            this.connections[existing] = item;
          } else {
            this.connections.unshift(item);
          }
        }
        if (this.connections.length > MAX_CONNECTIONS) {
          this.connections.splice(MAX_CONNECTIONS);
        }
      }
      this.notify();
    });
    this.coreState = this.core.getState();
    this.notify();
    const ok = await this.core.startLocal(filesDir);
    if (!ok) {
      this.coreState = this.core.getState();
      this.coreDetail = this.core.getDetail();
      this.notify();
    }
  }

  async refreshAll(): Promise<void> {
    if (!this.core.isConnected()) {
      return;
    }
    try {
      this.general = await this.core.general();
    } catch (err) {
      this.general = null;
    }
    this.notify();
    this.rules = await this.core.listRules();
    this.notify();
    try {
      await this.core.watchProxies();
    } catch (err) {
      // core may not have an active config yet
    }
    try {
      await this.core.watchConnections();
    } catch (err) {
      // optional subscription
    }
    try {
      await this.core.watchLogs();
    } catch (err) {
      // optional subscription
    }
    try {
      await this.core.watchTraffic(1000);
    } catch (err) {
      // optional subscription
    }
    this.notify();
  }

  // ---- Settings ------------------------------------------------------------

  private settingsPath(): string {
    return this.filesDir + '/settings.json';
  }

  private profilesPath(): string {
    return this.filesDir + '/profiles.json';
  }

  private readText(path: string): string {
    try {
      if (!fs.accessSync(path)) {
        return '';
      }
      return fs.readTextSync(path);
    } catch (err) {
      return '';
    }
  }

  private loadPersisted(): void {
    const settingsText = this.readText(this.settingsPath());
    if (settingsText !== '') {
      try {
        const parsed = JSON.parse(settingsText) as AppSettings;
        if (parsed !== null && typeof parsed === 'object') {
          const defaults = new PersistedSettings().settings;
          this.settings = {
            tunEnabled: parsed.tunEnabled !== undefined ? parsed.tunEnabled : defaults.tunEnabled,
            dnsServer: parsed.dnsServer !== undefined ? parsed.dnsServer : defaults.dnsServer,
            mixedPort: parsed.mixedPort !== undefined ? parsed.mixedPort : defaults.mixedPort,
            themeMode: parsed.themeMode !== undefined ? parsed.themeMode : defaults.themeMode,
            language: parsed.language !== undefined ? parsed.language : defaults.language,
            mtu: parsed.mtu !== undefined ? parsed.mtu : defaults.mtu,
            ipv4Address: parsed.ipv4Address !== undefined ? parsed.ipv4Address : defaults.ipv4Address,
            ipv6Enabled: parsed.ipv6Enabled !== undefined ? parsed.ipv6Enabled : defaults.ipv6Enabled
          };
        }
      } catch (err) {
        // keep defaults on corrupt file
      }
    }
    const profilesText = this.readText(this.profilesPath());
    if (profilesText !== '') {
      try {
        const parsed = JSON.parse(profilesText) as PersistedProfiles;
        if (parsed !== null && Array.isArray(parsed.profiles)) {
          this.profiles = parsed.profiles;
          this.selectedProfileId = parsed.selectedId !== undefined ? parsed.selectedId : '';
        }
      } catch (err) {
        // ignore corrupt file
      }
    }
  }

  private saveSettings(): void {
    if (this.filesDir === '') {
      return;
    }
    try {
      const file = fs.openSync(this.settingsPath(), fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      fs.writeSync(file.fd, JSON.stringify(this.settings));
      fs.closeSync(file);
    } catch (err) {
      // best effort
    }
  }

  private saveProfiles(): void {
    if (this.filesDir === '') {
      return;
    }
    try {
      const payload = new PersistedProfiles();
      payload.profiles = this.profiles;
      payload.selectedId = this.selectedProfileId;
      const file = fs.openSync(this.profilesPath(), fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      fs.writeSync(file.fd, JSON.stringify(payload));
      fs.closeSync(file);
    } catch (err) {
      // best effort
    }
  }

  updateSettings(patch: AppSettings): void {
    this.settings = patch;
    this.saveSettings();
    this.notify();
  }

  // ---- Profiles ------------------------------------------------------------

  private profileDir(): string {
    const dir = this.filesDir + '/profiles';
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir);
      }
    } catch (err) {
      // directory exists or cannot be created
    }
    return dir;
  }

  addProfileFromContent(name: string, content: string, type: string, url: string): ProfileItem {
    const id = util.generateRandomUUID(false);
    const path = this.profileDir() + '/' + id + '.yaml';
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      fs.writeSync(file.fd, content);
      fs.closeSync(file);
    } catch (err) {
      // ignored; item is still listed so the user sees the failure on apply
    }
    const item: ProfileItem = {
      id: id,
      name: name,
      type: type,
      path: path,
      url: url,
      selected: false,
      updatedAt: Date.now()
    };
    this.profiles.push(item);
    this.saveProfiles();
    this.notify();
    return item;
  }

  async addProfileFromUrl(name: string, url: string): Promise<boolean> {
    const content = await this.fetchProfile(url);
    if (content === null) {
      return false;
    }
    this.addProfileFromContent(name, content, 'url', url);
    return true;
  }

  private async fetchProfile(url: string): Promise<string | null> {
    try {
      const request = http.createHttp();
      const response = await request.request(url, {
        method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 15000,
        readTimeout: 20000
      });
      request.destroy();
      if (response.responseCode >= 200 && response.responseCode < 300) {
        return typeof response.result === 'string' ? response.result as string : JSON.stringify(response.result);
      }
      return null;
    } catch (err) {
      return null;
    }
  }

  async updateProfile(id: string): Promise<boolean> {
    const item = this.profiles.find((p: ProfileItem) => p.id === id);
    if (item === undefined) {
      return false;
    }
    if (item.type === 'url' && item.url !== undefined && item.url !== '') {
      const content = await this.fetchProfile(item.url);
      if (content === null) {
        return false;
      }
      try {
        const file = fs.openSync(item.path, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
        fs.writeSync(file.fd, content);
        fs.closeSync(file);
      } catch (err) {
        return false;
      }
    }
    item.updatedAt = Date.now();
    this.saveProfiles();
    this.notify();
    if (this.selectedProfileId === id) {
      await this.applyProfile(id);
    }
    return true;
  }

  async applyProfile(id: string): Promise<boolean> {
    const item = this.profiles.find((p: ProfileItem) => p.id === id);
    if (item === undefined) {
      return false;
    }
    this.selectedProfileId = id;
    for (const p of this.profiles) {
      p.selected = p.id === id;
    }
    this.saveProfiles();
    this.notify();
    if (!this.core.isConnected()) {
      return false;
    }
    try {
      await this.core.applyConfig(item.path, this.currentSelection());
      this.general = await this.core.general();
      this.rules = await this.core.listRules();
      await this.core.watchProxies();
      this.notify();
      return true;
    } catch (err) {
      return false;
    }
  }

  private currentSelection(): Record<string, Object> {
    const selection: Record<string, Object> = {};
    for (const g of this.groups) {
      if (g.now !== undefined && g.now !== '') {
        selection[g.name] = g.now;
      }
    }
    return selection;
  }

  deleteProfile(id: string): void {
    const idx = this.profiles.findIndex((p: ProfileItem) => p.id === id);
    if (idx < 0) {
      return;
    }
    const item = this.profiles[idx];
    try {
      fs.unlinkSync(item.path);
    } catch (err) {
      // already removed
    }
    this.profiles.splice(idx, 1);
    if (this.selectedProfileId === id) {
      this.selectedProfileId = '';
    }
    this.saveProfiles();
    this.notify();
  }
}
