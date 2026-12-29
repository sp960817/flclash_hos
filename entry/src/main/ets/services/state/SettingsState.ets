/**
 * SettingsState — WS2 feature state for the General / TUN / Port pages.
 *
 * Registered with `AppStore.get().registerFeature(new SettingsState())`
 * (key 'settings'); components read it through `SettingsState.get()` and
 * re-render on `AppStore.subscribe` notifications (host.requestRender()).
 *
 * What lives here:
 *  - a mirror of `config.general` (the core's settings in force: mixedPort,
 *    allowLan, authentication, tun state, findProcessMode, ...), refreshed on
 *    core connect and after every successful config.patch;
 *  - the app-level (local-only) prefs FlClash keeps in AppSettingProps that
 *    have no core field: delayTestTimeout, trafficStatistics, closeConnections,
 *    onlyStatisticsProxy, checkCertificate, openLogs, autoRun, appendSystemDns
 *    — persisted through SettingsStore (prefs.json, `settings.*` keys);
 *  - the local TUN creation params the VPN extension reads from
 *    AppStore.settings (tunEnabled / mtu / ipv4Address / dnsServer /
 *    ipv6Enabled) — these feed VpnExtension `conn.create` + `tun.start` and
 *    are NOT sent to the core by config.patch.
 *
 * `config.patch` only carries the fields the concord pin schema accepts
 * (ConfigPatchParams): tun{enable,device,autoRoute}, allowLan, bindAddress,
 * lanAllowedIps, lanDisallowedIps, mixedPort, findProcessMode, mode, logLevel,
 * ipv6, tcpConcurrent, externalController, secret, externalControllerCors,
 * unifiedDelay, authentication, hostCredential, geoAutoUpdate,
 * geoUpdateInterval, geoxUrl, options.
 */
import { AppStore } from '../AppStore';
import { FeatureHost, FeatureState } from './FeatureState';
import { GeneralState, RpcError } from '../models/CoreModels';
import { ConfigApi, ConfigIssue } from '../ConfigApi';
import { SettingsStore } from '../SettingsStore';
import { AppSettings } from '../Models';
import { DEFAULT_DELAY_TEST_TIMEOUT, DEFAULT_TUN_ADDRESS, DEFAULT_TUN_DNS, DEFAULT_TUN_MTU,
  MIN_TUN_MTU, MAX_TUN_MTU, DEFAULT_MIXED_PORT } from '../models/ConfigModels';

const PREF_PREFIX: string = 'settings.';

export class PatchOutcome {
  ok: boolean = false;
  message: string = '';
}

export class SettingsState extends FeatureState {
  readonly key: string = 'settings';
  private static inst: SettingsState | null = null;

  static get(): SettingsState {
    if (SettingsState.inst === null) {
      SettingsState.inst = new SettingsState();
      AppStore.get().registerFeature(SettingsState.inst);
    }
    return SettingsState.inst;
  }

  private session: number = 0;
  private host: FeatureHost | null = null;

  /** Last `config.general` answer (null while the core is disconnected). */
  general: GeneralState | null = null;
  loading: boolean = false;
  lastError: string = '';
  lastMessage: string = '';
  /** Bumped on every refresh so views can rebuild their fields. */
  revision: number = 0;

  // ---- local-only prefs (SettingsStore `settings.*`) ----------------------
  delayTestTimeout: number = DEFAULT_DELAY_TEST_TIMEOUT;
  trafficStatistics: boolean = true;
  closeConnections: boolean = true;
  onlyStatisticsProxy: boolean = false;
  checkCertificate: boolean = true;
  openLogs: boolean = false;
  autoRun: boolean = false;
  appendSystemDns: boolean = false;
  // ---- host-only settings (config.patch HostSettings / secret) -----------
  // config.general does NOT report externalController / secret / cors (nor the
  // authentication password: GeneralState.authentication lists user names
  // only), so the page keeps the last value it applied as a shadow pref.
  extController: boolean = false;
  secret: string = '';
  cors: boolean = false;
  authPass: string = '';

  attach(host: FeatureHost): void {
    this.host = host;
    const store: SettingsStore = SettingsStore.get();
    if (!store.isReady() && host.filesDir !== '') {
      store.init(host.filesDir);
    }
    this.delayTestTimeout = store.getNumber(PREF_PREFIX + 'delayTestTimeout', DEFAULT_DELAY_TEST_TIMEOUT);
    this.trafficStatistics = store.getBoolean(PREF_PREFIX + 'trafficStatistics', true);
    this.closeConnections = store.getBoolean(PREF_PREFIX + 'closeConnections', true);
    this.onlyStatisticsProxy = store.getBoolean(PREF_PREFIX + 'onlyStatisticsProxy', false);
    this.checkCertificate = store.getBoolean(PREF_PREFIX + 'checkCertificate', true);
    this.openLogs = store.getBoolean(PREF_PREFIX + 'openLogs', false);
    this.autoRun = store.getBoolean(PREF_PREFIX + 'autoRun', false);
    this.appendSystemDns = store.getBoolean(PREF_PREFIX + 'appendSystemDns', false);
    this.extController = store.getBoolean(PREF_PREFIX + 'extController', false);
    this.secret = store.getString(PREF_PREFIX + 'secret', '');
    this.cors = store.getBoolean(PREF_PREFIX + 'cors', false);
    this.authPass = store.getString(PREF_PREFIX + 'authPass', '');
  }

  onCoreConnected(): void {
    this.refresh();
  }

  onCoreDisconnected(): void {
    this.session++;
    this.general = null;
    this.loading = false;
    this.render();
  }

  dispose(): void {
    this.host = null;
    this.onCoreDisconnected();
    if (SettingsState.inst === this) {
      SettingsState.inst = null;
    }
  }

  private render(): void {
    if (this.host !== null) {
      this.host.requestRender('settings');
    }
  }

  // ---- config.general -----------------------------------------------------

  async refresh(): Promise<void> {
    if (this.loading) {
      return;
    }
    const session = this.session;
    this.loading = true;
    this.render();
    try {
      const g: GeneralState | null = await ConfigApi.general();
      if (session !== this.session) {
        return;
      }
      if (g !== null) {
        this.general = g;
        this.lastError = '';
      }
    } catch (err) {
      if (session !== this.session) {
        return;
      }
      // No config applied yet ('conflict: config.apply has not run') or the core is not
      // connected yet is a normal startup state, not a settings error to show in red.
      if (err instanceof RpcError && (err.kind === 'conflict' || err.kind === 'unavailable')) {
        this.general = null;
        this.lastError = '';
      } else {
        this.lastError = ConfigApi.describeError(err);
      }
    }
    this.loading = false;
    this.revision++;
    this.render();
  }

  isConnected(): boolean {
    return this.general !== null;
  }

  // ---- config.patch -------------------------------------------------------

  /** Sends `config.patch` with only the given fields; refreshes on success. */
  async patch(patch: Record<string, Object>, okMessage: string = ''): Promise<PatchOutcome> {
    const out: PatchOutcome = new PatchOutcome();
    if (Object.keys(patch).length === 0) {
      out.ok = false;
      out.message = 'nothing to patch';
      return out;
    }
    try {
      const seq: number = await ConfigApi.patch(patch);
      out.ok = true;
      out.message = okMessage !== '' ? okMessage : ('applied' + (seq >= 0 ? ' #' + seq : ''));
      this.lastMessage = out.message;
      this.lastError = '';
      await this.refresh();
    } catch (err) {
      out.ok = false;
      out.message = ConfigApi.describeError(err);
      this.lastError = out.message;
      this.lastMessage = '';
    }
    this.render();
    return out;
  }

  // ---- local pref setters --------------------------------------------------

  private setPrefBool(key: string, value: boolean): void {
    SettingsStore.get().setBoolean(PREF_PREFIX + key, value);
    this.render();
  }

  setDelayTestTimeout(value: number): void {
    this.delayTestTimeout = value;
    SettingsStore.get().setNumber(PREF_PREFIX + 'delayTestTimeout', value);
    this.render();
  }

  setTrafficStatistics(value: boolean): void {
    this.trafficStatistics = value;
    this.setPrefBool('trafficStatistics', value);
  }

  setCloseConnections(value: boolean): void {
    this.closeConnections = value;
    this.setPrefBool('closeConnections', value);
  }

  setOnlyStatisticsProxy(value: boolean): void {
    if (this.onlyStatisticsProxy === value) {
      return;
    }
    this.onlyStatisticsProxy = value;
    this.setPrefBool('onlyStatisticsProxy', value);
    AppStore.get().onTrafficPreferenceChanged();
  }

  setCheckCertificate(value: boolean): void {
    this.checkCertificate = value;
    this.setPrefBool('checkCertificate', value);
  }

  setOpenLogs(value: boolean): void {
    this.openLogs = value;
    this.setPrefBool('openLogs', value);
  }

  setAutoRun(value: boolean): void {
    this.autoRun = value;
    this.setPrefBool('autoRun', value);
  }

  setAppendSystemDns(value: boolean): void {
    this.appendSystemDns = value;
    this.setPrefBool('appendSystemDns', value);
  }

  setExtController(value: boolean): void {
    this.extController = value;
    this.setPrefBool('extController', value);
  }

  setCors(value: boolean): void {
    this.cors = value;
    this.setPrefBool('cors', value);
  }

  setSecret(value: string): void {
    this.secret = value;
    SettingsStore.get().setString(PREF_PREFIX + 'secret', value);
    this.render();
  }

  setAuthPass(value: string): void {
    this.authPass = value;
    SettingsStore.get().setString(PREF_PREFIX + 'authPass', value);
    this.render();
  }

  // ---- local TUN creation params (AppStore.settings → VpnExtension) --------

  localSettings(): AppSettings {
    return AppStore.get().settings;
  }

  private commitLocal(next: AppSettings): void {
    AppStore.get().updateSettings(next);
  }

  private copyLocal(): AppSettings {
    const s: AppSettings = AppStore.get().settings;
    const next: AppSettings = {
      tunEnabled: s.tunEnabled,
      dnsServer: s.dnsServer,
      mixedPort: s.mixedPort,
      themeMode: s.themeMode,
      language: s.language,
      mtu: s.mtu,
      ipv4Address: s.ipv4Address,
      ipv6Enabled: s.ipv6Enabled
    };
    return next;
  }

  setLocalMtu(mtu: number): void {
    let v: number = Math.floor(mtu);
    if (!isFinite(v) || v < MIN_TUN_MTU) {
      v = MIN_TUN_MTU;
    }
    if (v > MAX_TUN_MTU) {
      v = MAX_TUN_MTU;
    }
    const next: AppSettings = this.copyLocal();
    next.mtu = v;
    this.commitLocal(next);
  }

  setLocalAddress(address: string): void {
    const next: AppSettings = this.copyLocal();
    next.ipv4Address = address.trim() === '' ? DEFAULT_TUN_ADDRESS : address.trim();
    this.commitLocal(next);
  }

  setLocalDns(dns: string): void {
    const next: AppSettings = this.copyLocal();
    next.dnsServer = dns.trim() === '' ? DEFAULT_TUN_DNS : dns.trim();
    this.commitLocal(next);
  }

  setLocalIpv6(enabled: boolean): void {
    const next: AppSettings = this.copyLocal();
    next.ipv6Enabled = enabled;
    this.commitLocal(next);
  }

  setLocalTunEnabled(enabled: boolean): void {
    const next: AppSettings = this.copyLocal();
    next.tunEnabled = enabled;
    this.commitLocal(next);
  }

  setLocalMixedPort(port: number): void {
    const next: AppSettings = this.copyLocal();
    next.mixedPort = port > 0 && port <= 65535 ? port : DEFAULT_MIXED_PORT;
    this.commitLocal(next);
  }

  /** True when the local TUN params fall back to defaults (for the honest caption). */
  localDefaultsNote(): string {
    return 'local: VpnExtension conn.create / tun.start';
  }
}

/** Runs config.validate for a profile path (used by the validate action, if any). */
export async function validateProfilePath(path: string): Promise<ConfigIssue[]> {
  return ConfigApi.validate(path);
}
