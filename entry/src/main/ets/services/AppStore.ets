/**
 * Reactive application store shared by all pages (WS0 rewrite).
 *
 * Holds the UI-facing state (profiles, settings, live core streams), persists
 * settings/profiles into the app's files dir and subscribes to the typed
 * ConcordCore sinks (proxy.watch snapshot+deltas, connection.watch
 * snapshot+deltas, traffic, log, engine.state, dns, route, events, mesh).
 *
 * Single-core ownership (WS0):
 *  - UI process (`init(filesDir, 'ui')`): if `filesDir/concord-session.json`
 *    exists it dials the VPN extension's core (`connectExternal`); otherwise
 *    it starts its own local core. A 2 s monitor follows the session file:
 *    when the VPN extension publishes one it hands its local core over
 *    (`releaseLocalForExtension`) and dials the extension; when the file
 *    disappears it drops the external session and tries the local core again.
 *  - Extension process (`init(filesDir, 'extension')`): always starts the
 *    local core and publishes the session file.
 *
 * Extension point for later workstreams: `registerFeature(state: FeatureState)`
 * (services/state/FeatureState.ets). They keep their own state and call
 * `ConcordCore.get().request(method, params)` — no edits to this file needed.
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { connection, http } from '@kit.NetworkKit';
import native from 'libconcordbridge.so';
import { VpnDiagnostics } from './VpnDiagnostics';
import { BusinessError, commonEventManager, systemDateTime } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConcordCore, Params } from './ConcordCore';
import { SettingsStore } from './SettingsStore';
import { CoreRole, CoreSession, CoreSessionInfo, SESSION_FILE_NAME, sessionUptimeMs } from './CoreSession';
import { computeSessionElapsedMs } from './models/DashboardModels';
import { FeatureHost, FeatureState } from './state/FeatureState';
import {
  AppSettings,
  ConnectionItem,
  CoreState,
  GeneralState,
  LogItem,
  ProfileItem,
  ProxyGroup,
  RuleItem,
  TrafficSample,
  trafficSampleOf
} from './Models';
import {
  ConnectionDelta,
  ConnectionInfo,
  CoreEvent,
  CoreStats,
  EngineStatus,
  LogEntry,
  MeshStatus,
  ProxyGroups,
  RouteStamp,
  Traffic,
  WarningInfo,
  applyConnectionDelta,
  asRecord,
  emptyProxyGroups,
  proxyGroupsToUi,
  recStr,
  toConnectionItem,
  toLogItem
} from './models/CoreModels';

export const MAX_LOGS: number = 500;
export const MAX_CONNECTIONS: number = 300;
export const MAX_CORE_EVENTS: number = 100;
/** How often the UI process follows the extension's session file. */
export const OWNER_POLL_MS: number = 2000;
/** Fast dial attempts before switching to the regular monitor cadence. */
export const MAX_SESSION_ATTEMPTS: number = 5;
/** Fast owner-handover retry interval while the VPN extension is starting. */
export const OWNER_FAST_POLL_MS: number = 300;
/** How long a start/stop request keeps retrying the owner hand-over. */
export const OWNER_ATTACH_WINDOW_MS: number = 15000;
/** hilog domain/tag shared by the FlClash runtime logs (`[FlClash] ...`). */
export const FLCLASH_LOG_DOMAIN: number = 0x0f1c;
export const FLCLASH_LOG_TAG: string = 'FlClash';
/** Debounce of @ohos.net.connection default-network events before network.update. */
export const NET_REPORT_DEBOUNCE_MS: number = 300;
/** Background fallback cadence while the session watcher handles events. */
export const OWNER_BG_POLL_MS: number = 30000;
/** Upper bound of the watcher-less background backoff. */
export const OWNER_BG_MAX_POLL_MS: number = 60000;
/** Upper bound of reconnect backoff after the fast attempts are exhausted. */
export const OWNER_RECONNECT_MAX_MS: number = 30000;
/** Bounded retry delays after a failed network.update. */
export const NET_RETRY_BASE_MS: number = 1000;
export const NET_RETRY_MAX_MS: number = 8000;
export const NET_RETRY_MAX_ATTEMPTS: number = 3;

/** Default network snapshot read from @ohos.net.connection. */
interface NetStateInfo {
  /** netId + interfaceName of the default network; '' when offline. */
  uplink: string;
  /** Socket addresses ("1.1.1.1:53" / "[::1]:53") of the system resolvers. */
  dns: string[];
  dnsKey: string;
}

/** System resolver → socket address string (concord parses SocketAddr). */
function dnsSocketAddress(addr: string, family: number, port: number): string {
  const p = port > 0 ? port : 53;
  if (family === 2 || addr.indexOf(':') >= 0) {
    return '[' + addr + ']:' + p;
  }
  return addr + ':' + p;
}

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

/** FeatureHost handed to FeatureState.attach(). */
class StoreFeatureHost implements FeatureHost {
  private store: AppStore;

  constructor(store: AppStore) {
    this.store = store;
  }

  get core(): ConcordCore {
    return this.store.core;
  }

  get filesDir(): string {
    return this.store.filesDir;
  }

  requestRender(topic: string = ''): void {
    this.store.notify(topic);
  }
}

export type StoreListener = () => void;

class StoreSubscription {
  listener: StoreListener;
  /** Empty = legacy subscriber receives every notification. */
  topics: string[];

  constructor(listener: StoreListener, topics: string[]) {
    this.listener = listener;
    this.topics = topics;
  }
}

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
  role: CoreRole = 'ui';
  coreState: CoreState = 'disconnected';
  coreDetail: string = '';
  /** Which core this process talks to: 'none' | 'local' | 'extension'. */
  coreOwner: string = 'none';
  profiles: ProfileItem[] = [];
  selectedProfileId: string = '';
  /** Raw proxy.watch state (snapshot + deltas applied). */
  proxyState: ProxyGroups = emptyProxyGroups();
  /** UI projection of proxyState (what views render). */
  groups: ProxyGroup[] = [];
  selectedGroupName: string = '';
  rules: RuleItem[] = [];
  ruleFilter: string = '';
  connectionInfos: ConnectionInfo[] = [];
  connections: ConnectionItem[] = [];
  logs: LogItem[] = [];
  coreEvents: CoreEvent[] = [];
  engineStatus: EngineStatus | null = null;
  route: RouteStamp | null = null;
  meshStatus: MeshStatus | null = null;
  traffic: TrafficSample = { up: 0, down: 0, totalUp: 0, totalDown: 0, ts: 0 };
  trafficHistoryUp: number[] = [];
  trafficHistoryDown: number[] = [];
  settings: AppSettings = new PersistedSettings().settings;
  general: GeneralState | null = null;
  lastWarnings: WarningInfo[] = [];
  lastApplyError: string = '';
  vpnActive: boolean = false;
  // vpnActive also means "can stop" during recipe apply. IPC alone is not readiness.
  private pendingStopKey = '';

  get vpnStopping(): boolean {
    return this.pendingStopKey !== '' &&
      (this.vpnSessionKey || this.sessionAttemptKey) === this.pendingStopKey;
  }

  get tunReady(): boolean {
    return !this.vpnStopping && this.coreOwner === 'extension' && this.vpnActive && this.vpnSessionKey !== '' &&
      (this.sessionStartedAt > 0 || this.sessionStartedUptimeMs > 0);
  }

  /** Revalidate after suspended UI preparation, without waiting for owner RPCs. */
  confirmTunnel(key: string): boolean {
    if (!this.tunReady || this.vpnSessionKey !== key || !this.core.isExternalConnected()) {
      return false;
    }
    const snapshot = CoreSession.read(this.filesDir);
    return snapshot !== null && CoreSession.key(snapshot) === key &&
      (snapshot.startedAt > 0 || snapshot.startedUptimeMs > 0);
  }

  /** Increments on an explicit stop or confirmed session removal, never on EOF alone. */
  vpnStopEpoch: number = 0;
  /** Session key the UI is currently attached to ('' when none). */
  vpnSessionKey: string = '';
  /** Start stamps of the active extension session (0 = unknown / not running). */
  sessionStartedAt: number = 0;
  sessionStartedUptimeMs: number = 0;
  initDone: boolean = false;

  private listeners: StoreSubscription[] = [];
  private lastEngineState: string = '';
  private sessionGeneration: number = 0;
  private refreshGeneration: number = 0;
  private generalGeneration: number = 0;
  private stoppedSessionKey: string = '';
  private features: Map<string, FeatureState> = new Map<string, FeatureState>();
  private featureHost: StoreFeatureHost = new StoreFeatureHost(this);
  private uiForeground: boolean = true;
  private ownerWatcher: fs.Watcher | null = null;
  private logNotifyTimer: number = -1;
  private ownerTimer: number = -1;
  private ownerTimerMs: number = -1;
  private ownerBackoffMs: number = OWNER_POLL_MS;
  private ownerReadErrorLogged: boolean = false;
  private connectionsDirty: boolean = false;
  private syncingOwner: boolean = false;
  private attachTimer: number = -1;
  private attachDeadline: number = 0;
  private attachReason: string = '';
  private syncPumpRunning: boolean = false;
  private localTried: boolean = false;
  private sessionAttemptKey: string = '';
  private sessionAttempts: number = 0;
  private nextSessionRetry: number = 0;
  // ---- default-network monitor (network.update, FIX-C gap 13) -------------
  private netMonitorStarted: boolean = false;
  private netRegistrationTimer = -1;
  private netRegistrationFailures = 0;
  private tunnelTimer = -1;
  private screen?: commonEventManager.CommonEventSubscriber;
  private sleepBaseline = -1;
  private sampling = false;
  private netEpoch: number = 0;
  private netReportedUplink: string = '';
  private netReportedDnsKey: string = '';
  private netOfflinePending: boolean = false;
  private netDirty: boolean = false;
  private netFlushRunning: boolean = false;
  private netWaiters: (() => void)[] = [];
  private netDebounceTimer: number = -1;
  private netRetryTimer: number = -1;
  private netRetryAttempts: number = 0;
  private netConn: connection.NetConnection | null = null;
  private netAvailableCb: ((data: connection.NetHandle) => void) | null = null;
  private netLostCb: ((data: connection.NetHandle) => void) | null = null;
  private netCapsCb: ((data: connection.NetCapabilityInfo) => void) | null = null;
  private netPropsCb: ((data: connection.NetConnectionPropertyInfo) => void) | null = null;
  /** Count of network.update calls sent (diagnostics). */
  networkUpdatesSent: number = 0;

  /**
   * Subscribes a UI listener. `topics` narrows high-frequency stream events
   * (traffic, connections, logs, proxies, ...); an empty list keeps the
   * legacy receive-everything behavior. Generic notify() calls (profiles,
   * settings, feature changes without a topic) still reach every listener.
   */
  subscribe(listener: StoreListener, topics: string[] = []): () => void {
    const subscription = new StoreSubscription(listener, topics.slice());
    this.listeners.push(subscription);
    return () => {
      const idx = this.listeners.indexOf(subscription);
      if (idx >= 0) {
        this.listeners.splice(idx, 1);
      }
    };
  }

  /**
   * Notifies listeners. An empty topic is a generic state change and fans out
   * to everyone; a named topic only reaches listeners scoped to that topic
   * (plus legacy unscoped listeners).
   */
  notify(topic: string = ''): void {
    const current = this.listeners.slice();
    for (const subscription of current) {
      if (topic === '' || subscription.topics.length === 0 || subscription.topics.indexOf(topic) >= 0) {
        subscription.listener();
      }
    }
  }

  /** Runtime diagnostics (visible as `[FlClash] ...` in hilog, tag FlClash). */
  private log(msg: string): void {
    hilog.info(FLCLASH_LOG_DOMAIN, FLCLASH_LOG_TAG, '[FlClash] %{public}s', msg);
  }

  // ---- Feature registry hook (WS1..WS9 state containers) ------------------

  /**
   * Registers a feature's own state container. Idempotent per key (re-registering
   * the same instance is a no-op; a different instance replaces the old one).
   */
  registerFeature(state: FeatureState): void {
    const existing = this.features.get(state.key);
    if (existing === state) {
      return;
    }
    if (existing !== undefined) {
      existing.dispose();
    }
    this.features.set(state.key, state);
    if (!this.uiForeground) {
      state.onForegroundChanged(false);
    }
    state.attach(this.featureHost);
    if (this.coreState === 'connected') {
      state.onCoreConnected();
    }
    this.notify();
  }

  unregisterFeature(key: string): void {
    const existing = this.features.get(key);
    if (existing === undefined) {
      return;
    }
    this.features.delete(key);
    existing.dispose();
    this.notify();
  }

  getFeature(key: string): FeatureState | null {
    const found = this.features.get(key);
    return found !== undefined ? found : null;
  }

  // ---- Lifecycle ----------------------------------------------------------

  /**
   * Called once from EntryAbility (role 'ui') or the VPN extension (role 'extension').
   */
  async init(filesDir: string, role: CoreRole = 'ui'): Promise<void> {
    if (this.initDone) {
      return;
    }
    this.initDone = true;
    this.role = role;
    this.filesDir = filesDir;
    this.log('init role=' + role + ' filesDir=' + filesDir);
    this.loadPersisted();
    this.wireCoreSinks();
    this.coreState = this.core.getState();
    this.notify('core');
    if (role === 'extension') {
      await this.tryStartLocalCore(true);
      return;
    }
    // Serialize cold start with onForeground. A transient dial failure must
    // not immediately start a second listener on the extension's socket.
    this.startOwnerMonitor();
    await this.syncCoreOwner();
    if (this.sessionAttempts > 0 && this.ownerTimer !== -1) {
      this.requestOwnerSync('init-retry');
    }
  }

  /**
   * Running duration of the active extension VPN session in ms, or -1 when
   * the session is not attached or has no trusted start stamp yet.
   */
  sessionElapsedMs(): number {
    if (this.role !== 'ui' || this.coreOwner !== 'extension' || !this.vpnActive) {
      return -1;
    }
    if (this.sessionStartedAt <= 0 && this.sessionStartedUptimeMs <= 0) {
      return -1;
    }
    return computeSessionElapsedMs(this.sessionStartedAt, this.sessionStartedUptimeMs,
      Date.now(), sessionUptimeMs());
  }

  /** Mirrors the published session's start stamps into the UI state. */
  private applySessionTiming(session: CoreSessionInfo | null): boolean {
    if (session !== null) {
      VpnDiagnostics.attach(session.diagnosticId ?? 0);
    }
    const rawAt: number = session !== null ? session.startedAt : 0;
    const rawUp: number = session !== null ? session.startedUptimeMs : 0;
    const at: number = typeof rawAt === 'number' && isFinite(rawAt) && rawAt > 0 ? Math.floor(rawAt) : 0;
    const up: number = typeof rawUp === 'number' && isFinite(rawUp) && rawUp > 0 ? Math.floor(rawUp) : 0;
    if (at === this.sessionStartedAt && up === this.sessionStartedUptimeMs) {
      return false;
    }
    this.sessionStartedAt = at;
    this.sessionStartedUptimeMs = up;
    return true;
  }

  private async tryStartLocalCore(publishSession: boolean): Promise<boolean> {
    if (this.localTried && !publishSession) {
      return false;
    }
    this.localTried = true;
    // The extension monitors its own uplink. An attached UI must not send
    // a second network.update for the same change.
    this.startNetworkMonitor();
    const ok = await this.core.startLocal(this.filesDir, publishSession);
    this.coreState = this.core.getState();
    this.coreDetail = this.core.getDetail();
    if (ok) {
      this.coreOwner = publishSession ? 'extension' : 'local';
    } else {
      this.stopNetworkMonitor();
      this.coreOwner = 'none';
    }
    this.notify('core');
    return ok;
  }

  setUiForeground(value: boolean): void {
    if (this.role !== 'ui' || !this.initDone) {
      return;
    }
    const changed = this.uiForeground !== value;
    this.uiForeground = value;
    if (value) {
      this.nextSessionRetry = 0;
      if (this.connectionsDirty) {
        // Project the raw connection book immediately on return to foreground.
        this.projectConnections();
      }
    } else {
      this.connectionsDirty = true;
    }
    if (changed) {
      this.pauseOwnerPolling();
    }
    this.ownerBackoffMs = OWNER_POLL_MS;
    if (this.ownerTimer === -1) {
      this.startOwnerMonitor();
    } else {
      this.refreshOwnerTimerInterval();
    }
    if (!changed) {
      return;
    }
    this.features.forEach((feature: FeatureState) => {
      feature.onForegroundChanged(value);
    });
    if (!value) {
      // Keep log history, engine events and the bounded VPN attach pump alive.
      // UI connection projection is deferred; raw deltas still update connectionInfos.
      this.core.unwatch('connectionCounters');
      this.core.unwatch('traffic');
      if (this.logNotifyTimer !== -1) {
        clearTimeout(this.logNotifyTimer);
        this.logNotifyTimer = -1;
      }
      return;
    }
    this.notify('core');
    if (this.core.isConnected()) {
      this.core.watchConnectionCounters().catch(() => {
        // A concurrent reconnect refreshes the streams itself.
      });
      this.watchTrafficPreference().catch(() => {
        // A concurrent reconnect refreshes the streams itself.
      });
    }
    if (this.netMonitorStarted) {
      this.replayNetworkChange();
    }
  }

  private pauseOwnerPolling(): void {
    if (this.ownerTimer !== -1) {
      clearInterval(this.ownerTimer);
      this.ownerTimer = -1;
    }
    this.ownerTimerMs = -1;
  }

  /** True while the session file names an external session that is not attached. */
  private ownerRecoveringExternal(): boolean {
    return this.sessionAttemptKey !== '' && this.sessionAttemptKey !== this.stoppedSessionKey &&
      !this.core.isExternalConnected();
  }

  /** True while a bounded fast reconnect/attach attempt should use the short cadence. */
  private ownerFastRecovery(): boolean {
    if (this.core.getState() === 'connecting' || this.syncPumpRunning) {
      return true;
    }
    if (this.sessionAttempts > 0 && this.sessionAttempts < MAX_SESSION_ATTEMPTS) {
      return true;
    }
    return this.ownerRecoveringExternal() && this.sessionAttempts < MAX_SESSION_ATTEMPTS;
  }

  /** Current owner-monitor cadence: foreground takes priority over bounded recovery/backoff. */
  private ownerPollDelay(): number {
    if (this.uiForeground) {
      return OWNER_POLL_MS;
    }
    if (this.ownerFastRecovery()) {
      return OWNER_POLL_MS;
    }
    if (this.ownerWatcher !== null) {
      return OWNER_BG_POLL_MS;
    }
    return this.ownerBackoffMs;
  }

  private refreshOwnerTimerInterval(): void {
    if (this.ownerTimer === -1) {
      return;
    }
    const delay = this.ownerPollDelay();
    if (delay === this.ownerTimerMs) {
      return;
    }
    this.pauseOwnerPolling();
    this.startOwnerMonitor();
  }

  private onOwnerTimerTick(): void {
    const run: Promise<void> = this.syncPumpRunning
      ? Promise.resolve()
      : this.syncCoreOwner().catch(() => {
        // monitor retries on the next tick
      });
    run.then(() => {
      if (!this.uiForeground && this.ownerWatcher === null) {
        if (this.ownerFastRecovery()) {
          this.ownerBackoffMs = OWNER_POLL_MS;
        } else {
          this.ownerBackoffMs = Math.min(this.ownerBackoffMs * 2, OWNER_BG_MAX_POLL_MS);
        }
      }
      this.refreshOwnerTimerInterval();
    });
  }

  private startOwnerMonitor(): void {
    if (this.ownerTimer !== -1) {
      return;
    }
    if (this.ownerWatcher === null) {
      try {
        // CoreSession publishes by atomic rename. Observe the directory so
        // replacing or deleting the file never invalidates the watch.
        const movedToOrDeleted = 0x80 | 0x200;
        const watcher = fs.createWatcher(this.filesDir, movedToOrDeleted, (event) => {
          if (this.ownerWatcher !== null && (event.fileName === SESSION_FILE_NAME ||
            event.fileName.endsWith('/' + SESSION_FILE_NAME))) {
            this.syncCoreOwner().catch(() => {
              // Periodic fallback also handles transient dial failures.
            });
          }
        });
        watcher.start();
        this.ownerWatcher = watcher;
      } catch {
        // Watcher unavailable: keep the periodic fallback (with background backoff).
      }
    }
    const interval = this.ownerPollDelay();
    this.ownerTimerMs = interval;
    this.ownerTimer = setInterval(() => {
      this.onOwnerTimerTick();
    }, interval);
  }

  /**
   * Fast owner hand-over pump: called right after the VPN extension was asked
   * to start/stop (and from core state changes). Retries syncCoreOwner every
   * OWNER_FAST_POLL_MS until the UI is attached to the extension's core (or the
   * window expires), so the UI never depends on the 2 s monitor timer alone.
   */
  requestOwnerSync(reason: string, windowMs: number = OWNER_ATTACH_WINDOW_MS): void {
    if (this.role !== 'ui' || this.filesDir === '') {
      return;
    }
    this.attachReason = reason;
    this.attachDeadline = Date.now() + windowMs;
    this.ownerBackoffMs = OWNER_POLL_MS;
    this.refreshOwnerTimerInterval();
    this.log('requestOwnerSync reason=' + reason + ' windowMs=' + windowMs.toString()
      + ' owner=' + this.coreOwner + ' state=' + this.core.getState());
    this.pumpOwnerSync();
  }

  private stopAttachPump(why: string): void {
    if (this.attachTimer !== -1) {
      clearTimeout(this.attachTimer);
      this.attachTimer = -1;
    }
    if (this.attachReason === 'vpn-start' && !this.core.isExternalConnected()) {
      this.vpnActive = false;
      this.notify('core');
    }
    this.syncPumpRunning = false;
    this.attachDeadline = 0;
    this.log('owner sync pump stopped (' + why + ') reason=' + this.attachReason
      + ' owner=' + this.coreOwner + ' state=' + this.core.getState());
  }

  private pumpOwnerSync(): void {
    if (this.syncPumpRunning || this.attachDeadline === 0) {
      return;
    }
    this.syncPumpRunning = true;
    const step = (): void => {
      this.syncCoreOwner().then(() => {
        if (this.coreOwner === 'extension' && this.core.isExternalConnected()) {
          this.stopAttachPump('attached');
          return;
        }
        if (this.attachDeadline !== 0 && Date.now() < this.attachDeadline) {
          this.attachTimer = setTimeout(() => {
            this.attachTimer = -1;
            step();
          }, OWNER_FAST_POLL_MS);
          return;
        }
        this.stopAttachPump('window elapsed');
      }).catch(() => {
        if (this.attachDeadline !== 0 && Date.now() < this.attachDeadline) {
          this.attachTimer = setTimeout(() => {
            this.attachTimer = -1;
            step();
          }, OWNER_FAST_POLL_MS);
        } else {
          this.stopAttachPump('error');
        }
      });
    };
    step();
  }

  /** Stops the session-file monitor + any fast hand-over pump (tests / teardown). */
  stopOwnerMonitor(): void {
    this.pauseOwnerPolling();
    this.ownerBackoffMs = OWNER_POLL_MS;
    if (this.ownerWatcher !== null) {
      try {
        this.ownerWatcher.stop();
      } catch {
        // Already removed by the system.
      }
      this.ownerWatcher = null;
    }
    if (this.attachTimer !== -1) {
      clearTimeout(this.attachTimer);
      this.attachTimer = -1;
    }
    this.attachDeadline = 0;
    this.syncPumpRunning = false;
  }

  /**
   * Single-core follow-up, runs every OWNER_POLL_MS in the UI process and on
   * EntryAbility.onForeground: switch to the extension's core when its
   * session file appears, drop it and try the local core when it is gone.
   */
  async syncCoreOwner(): Promise<void> {
    if (this.role !== 'ui' || this.syncingOwner || this.filesDir === '') {
      return;
    }
    this.syncingOwner = true;
    try {
      const read = CoreSession.inspect(this.filesDir);
      if (read.status === 'error') {
        // A present-but-unreadable/malformed file is not an absent session.
        // Keep any attached external core and its timing intact; retry later.
        // While recovering an external attachment, persistent read errors
        // consume the same bounded fast-recovery budget as failed dials.
        if (this.ownerRecoveringExternal() && this.sessionAttempts < MAX_SESSION_ATTEMPTS) {
          this.sessionAttempts++;
          if (this.sessionAttempts >= MAX_SESSION_ATTEMPTS) {
            this.nextSessionRetry = Date.now() + OWNER_POLL_MS;
          }
        }
        if (!this.ownerReadErrorLogged) {
          this.log('syncCoreOwner: session read error (' + read.error + ')');
          this.ownerReadErrorLogged = true;
        }
        return;
      }
      this.ownerReadErrorLogged = false;
      const session = read.status === 'ok' ? read.info : null;
      if (session !== null) {
        const key = CoreSession.key(session);
        if (this.core.isExternalConnected()) {
          if (key === this.sessionAttemptKey && key !== this.stoppedSessionKey) {
            if (this.applySessionTiming(session)) {
              this.notify('core');
            }
            return;
          }
          // The socket path is reused. A new token means a new process,
          // even if EOF from the old process has not been delivered yet.
          this.core.closeExternal();
        }
        if (key === this.stoppedSessionKey) {
          return;
        }
        if (this.core.getState() === 'connecting') {
          this.log('syncCoreOwner: dial already in progress (state=connecting)');
          return;
        }
        if (key !== this.sessionAttemptKey) {
          this.sessionAttemptKey = key;
          this.sessionAttempts = 0;
        }
        // A local core that came up after an earlier failed attempt for this very
        // session entry means the file is stale (crashed extension): keep local.
        const localHealthy = this.core.isLocalActive() && this.core.getState() === 'connected'
          && this.sessionAttempts > 0;
        if (localHealthy) {
          return;
        }
        if (this.sessionAttempts >= MAX_SESSION_ATTEMPTS) {
          if (Date.now() < this.nextSessionRetry) {
            return;
          }
          // A timeout alone cannot establish that the extension has exited.
          // Only consider a local listener if the socket itself is gone.
          if (!this.core.isLocalActive() && !this.core.isLocalRetired() && !this.localTried) {
            let missing = false;
            try {
              missing = !fs.accessSync(CoreSession.socketPath(this.filesDir));
            } catch (err) {
              // Unknown socket state: keep retrying the published session.
            }
            const again = CoreSession.inspect(this.filesDir);
            if (missing && again.status === 'ok' && again.info !== null &&
              key === CoreSession.key(again.info)) {
              await this.tryStartLocalCore(false);
              return;
            }
          }
        }
        this.sessionAttempts++;
        // Bound the fast retries: the first MAX_SESSION_ATTEMPTS stay at the
        // base interval, later attempts back off exponentially up to the cap.
        const overflow = Math.max(0, this.sessionAttempts - MAX_SESSION_ATTEMPTS);
        const retryDelay = Math.min(OWNER_POLL_MS * Math.pow(2, overflow), OWNER_RECONNECT_MAX_MS);
        this.nextSessionRetry = Date.now() + retryDelay;
        this.log('syncCoreOwner: session file present (attempt ' + this.sessionAttempts.toString()
          + '), dialling ' + session.socket);
        if (this.netMonitorStarted) {
          this.stopNetworkMonitor();
        }
        if (this.core.isLocalActive()) {
          this.core.releaseLocalForExtension();
        }
        const ok = await this.core.connectExternal(session.socket, session.token, this.filesDir);
        this.log('syncCoreOwner: connectExternal ok=' + (ok ? 'true' : 'false')
          + ' state=' + this.core.getState());
        if (ok && this.core.isExternalConnected() && key !== this.stoppedSessionKey) {
          // Validate the session and read its start stamps from ONE snapshot;
          // a replacement between two reads must not transfer the old link's
          // identity onto the new session's timing.
          const verifiedRead = CoreSession.inspect(this.filesDir);
          const verified = verifiedRead.status === 'ok' ? verifiedRead.info : null;
          if (verified !== null && CoreSession.key(verified) === key) {
            this.sessionAttempts = 0;
            this.coreOwner = 'extension';
            this.vpnActive = true;
            this.vpnSessionKey = key;
            this.applySessionTiming(verified);
            this.notify('core');
            return;
          }
        }
        if (!ok && this.sessionAttempts === MAX_SESSION_ATTEMPTS && key !== this.stoppedSessionKey) {
          VpnDiagnostics.record('uiAttachFailed', [this.sessionAttempts], session.diagnosticId ?? 0);
        }
        if (this.core.getState() !== 'disconnected' || this.core.isExternalActive()) {
          this.core.closeExternal();
        }
        return;
      }
      // No session file: VPN is off (or the extension is tearing down).
      const released = this.sessionAttemptKey !== '' && this.sessionAttemptKey !== this.stoppedSessionKey;
      if (released) {
        this.vpnStopEpoch++;
        this.vpnActive = false;
      }
      this.sessionAttemptKey = '';
      this.sessionAttempts = 0;
      this.vpnSessionKey = '';
      const timingCleared = this.applySessionTiming(null);
      if (this.core.isExternalActive()) {
        this.log('syncCoreOwner: no session file, closing external session');
        this.core.closeExternal();
        this.vpnActive = false;
        this.coreOwner = 'none';
        this.notify('core');
      } else if (timingCleared || released) {
        this.notify('core');
      }
      if (!this.core.isLocalActive() && !this.core.isLocalRetired() && !this.localTried
        && this.core.getState() !== 'connected' && this.core.getState() !== 'connecting') {
        await this.tryStartLocalCore(false);
      }
    } finally {
      this.syncingOwner = false;
      this.refreshOwnerTimerInterval();
    }
  }

  /** VpnManager.start() calls this right after the extension was asked to start. */
  onVpnStartRequested(): void {
    this.vpnActive = true;
    this.ownerBackoffMs = OWNER_POLL_MS;
    this.refreshOwnerTimerInterval();
    this.notify('core');
    // Dial the extension's core as soon as it publishes its session file; do not
    // wait for the 2 s monitor timer to fire.
    this.requestOwnerSync('vpn-start');
  }

  /**
   * Captures the session identity a stop request targets before awaiting the
   * extension. Prefer the in-memory attached/dialing session over the file.
   */
  captureVpnStopKey(): string {
    const memory = this.currentVpnSessionKey();
    if (memory !== '') {
      return memory;
    }
    return CoreSession.key(CoreSession.read(this.filesDir));
  }

  // A stalled stop RPC cannot hold an acquired task or retire a successor.
  beginVpnStop(key: string): void {
    this.pendingStopKey = key;
    this.notify('core');
  }

  /** In-memory identity of the session the UI currently owns (no disk read). */
  private currentVpnSessionKey(): string {
    if (this.vpnSessionKey !== '') {
      return this.vpnSessionKey;
    }
    if (this.sessionAttemptKey !== '' && this.sessionAttemptKey !== this.stoppedSessionKey &&
      this.core.isExternalActive()) {
      return this.sessionAttemptKey;
    }
    return '';
  }

  /** VpnManager.stop() calls this right after the extension was asked to stop. */
  onVpnStopRequested(accepted: boolean = true, requestedKey: string = ''): void {
    // Compare the identity captured when stop was requested against the
    // in-memory current session, not the session file: a read error at
    // acknowledgement time must not close/take over a replacement B.
    if (this.pendingStopKey === requestedKey) {
      this.pendingStopKey = '';
    }
    const currentKey = this.currentVpnSessionKey();
    if (requestedKey !== '' && currentKey !== '' && requestedKey !== currentKey) {
      this.requestOwnerSync('session-replaced');
      return;
    }
    this.stopAttachPump('vpn-stop');
    this.stoppedSessionKey = accepted ? (requestedKey !== '' ? requestedKey : currentKey) : '';
    this.vpnStopEpoch++;
    this.vpnSessionKey = '';
    this.ownerBackoffMs = OWNER_POLL_MS;
    this.refreshOwnerTimerInterval();
    if (this.core.isExternalConnected()) {
      this.core.closeExternal();
    }
    this.vpnActive = false;
    this.engineStatus = null;
    this.lastEngineState = '';
    this.applySessionTiming(null);
    this.notify('core');
    this.log('onVpnStopRequested: vpnActive=false, engineStatus cleared');
  }

  // ---- Core sinks -----------------------------------------------------------

  private wireCoreSinks(): void {
    this.core.onState((state: CoreState, detail: string) => {
      this.onCoreState(state, detail);
    });
    this.core.onEngineStatus((status: EngineStatus) => {
      if (this.core.isExternalActive() && this.sessionAttemptKey === this.stoppedSessionKey) {
        return;
      }
      const changed = status.state !== this.lastEngineState;
      if (changed) {
        this.log('engine status ' + (this.lastEngineState !== '' ? this.lastEngineState : '-') + ' -> ' + status.state + ' owner=' + this.coreOwner);
      }
      if (changed && this.role === 'extension') {
        VpnDiagnostics.record(status.state === 'running' ? 'engineRunning' : 'engineIdle');
      }
      this.lastEngineState = status.state;
      this.engineStatus = status;
      if (changed && this.role === 'ui'
        && (status.state === 'initialized' || status.state === 'configured' || status.state === 'running')) {
        // The core (re)applied a config — e.g. the extension applied the selected
        // profile after the UI had already dialled it: re-read config.general /
        // rule.list and retry any stream that failed before the config existed.
        this.refreshAll().catch(() => {
          // best effort; the next state change or refreshAll retries
        });
      }
      this.notify('core');
    });
    this.core.onTraffic((traffic: Traffic) => {
      this.onTrafficEvent(traffic);
    });
    this.core.onProxies((state: ProxyGroups) => {
      this.onProxiesState(state);
    });
    this.core.onConnections((snapshot: ConnectionInfo[] | null, delta: ConnectionDelta | null) => {
      this.onConnectionsEvent(snapshot, delta);
    });
    this.core.onLog((entry: LogEntry) => {
      this.onLogEntry(entry);
    });
    this.core.onRoute((stamp: RouteStamp) => {
      this.route = stamp;
      this.notify('route');
    });
    this.core.onMesh((status: MeshStatus) => {
      this.meshStatus = status;
      this.notify('mesh');
    });
    this.core.onEvents((event: CoreEvent) => {
      this.coreEvents.unshift(event);
      if (this.coreEvents.length > MAX_CORE_EVENTS) {
        this.coreEvents.splice(MAX_CORE_EVENTS);
      }
      this.applySelectionEvent(event);
      this.notify('events');
    });
  }

  private onCoreState(state: CoreState, detail: string): void {
    const previous = this.coreState;
    if (this.role === 'extension' && (state === 'connected' || previous === 'connected')) {
      VpnDiagnostics.record(state === 'connected' ? 'ipcUp' : 'ipcDown');
    }
    if (this.role === 'ui' && this.coreOwner === 'extension' && previous === 'connected' && state !== 'connected') {
      VpnDiagnostics.record('uiLost');
    }
    if (state === 'disconnected' && this.role === 'ui' && this.coreOwner === 'local' &&
      this.netMonitorStarted && !this.core.isLocalActive()) {
      this.stopNetworkMonitor();
    }
    this.coreState = state;
    this.coreDetail = detail;
    this.log('core state ' + previous + ' -> ' + state + ' (' + detail + ') owner=' + this.coreOwner
      + ' extActive=' + (this.core.isExternalActive() ? '1' : '0')
      + ' external=' + (this.core.isExternalConnected() ? '1' : '0')
      + ' local=' + (this.core.isLocalActive() ? '1' : '0'));
    // A state transition starts a fresh owner-monitor cadence: bounded fast
    // recovery after a drop, then the normal background watcher/backoff rate.
    this.ownerBackoffMs = OWNER_POLL_MS;
    this.refreshOwnerTimerInterval();
    // resubscribeAll can deliver snapshots while connecting. Clear on
    // teardown, before feature callbacks, never over the next handshake.
    if (state === 'disconnected' || state === 'error' || (previous === 'connected' && state !== 'connected')) {
      this.sessionGeneration++;
      this.refreshGeneration++;
      this.generalGeneration++;
      this.coreOwner = 'none';
      this.vpnActive = false;
      this.engineStatus = null;
      this.lastEngineState = '';
      this.general = null;
      this.rules = [];
      this.lastWarnings = [];
      this.lastApplyError = '';
      this.proxyState = emptyProxyGroups();
      this.groups = [];
      this.selectedGroupName = '';
      this.connectionInfos = [];
      this.connections = [];
      this.connectionsDirty = false;
      this.vpnSessionKey = '';
      this.route = null;
      this.meshStatus = null;
      this.coreEvents = [];
      this.traffic = { up: 0, down: 0, totalUp: 0, totalDown: 0, ts: 0 };
      this.trafficHistoryUp = [];
      this.trafficHistoryDown = [];
      this.sessionStartedAt = 0;
      this.sessionStartedUptimeMs = 0;
    }
    if (previous === 'connected' && state !== 'connected') {
      this.features.forEach((feature: FeatureState) => {
        feature.onCoreDisconnected();
      });
    }
    if (state === 'connected') {
      if (this.core.isExternalConnected()) {
        const session = CoreSession.read(this.filesDir);
        if (this.sessionAttemptKey === this.stoppedSessionKey || session === null ||
          this.sessionAttemptKey !== CoreSession.key(session)) {
          this.core.closeExternal();
          return;
        }
        this.coreOwner = 'extension';
        this.vpnActive = true;
        this.vpnSessionKey = CoreSession.key(session);
        this.applySessionTiming(session);
      } else if (this.core.isLocalActive()) {
        this.coreOwner = this.role === 'extension' ? 'extension' : 'local';
        if (this.role === 'extension' && this.tunnelTimer !== -1) {
          this.vpnActive = true;
        }
        this.vpnSessionKey = '';
        this.applySessionTiming(null);
      }
      this.notify('core');
      if (this.netMonitorStarted) {
        // Replay any network change observed while disconnected (and refresh a
        // failed previous report) after this session is fully validated.
        this.replayNetworkChange();
      }
      if (this.role !== 'extension') {
        // The extension process owns the core but has no UI: it skips the
        // general/rules refresh and the live streams; it only applies config.
        this.refreshAll().catch(() => {
          // refreshAll reports failures via state fields
        });
      }
      this.features.forEach((feature: FeatureState) => {
        feature.onCoreConnected();
      });
      return;
    }
    this.notify('core');
  }

  private onTrafficEvent(traffic: Traffic): void {
    this.traffic = trafficSampleOf(traffic, Date.now());
    this.trafficHistoryUp.push(traffic.up);
    this.trafficHistoryDown.push(traffic.down);
    if (this.trafficHistoryUp.length > 60) {
      this.trafficHistoryUp.splice(0, this.trafficHistoryUp.length - 60);
      this.trafficHistoryDown.splice(0, this.trafficHistoryDown.length - 60);
    }
    this.notify('traffic');
  }

  private onProxiesState(state: ProxyGroups): void {
    this.proxyState = state;
    this.groups = proxyGroupsToUi(state);
    if (this.groups.length > 0) {
      const stillThere = this.groups.findIndex((g: ProxyGroup) => g.name === this.selectedGroupName) >= 0;
      if (!stillThere) {
        this.selectedGroupName = this.groups[0].name;
      }
    } else {
      this.selectedGroupName = '';
    }
    this.notify('proxies');
  }

  private onConnectionsEvent(snapshot: ConnectionInfo[] | null, delta: ConnectionDelta | null): void {
    let infos: ConnectionInfo[];
    if (snapshot !== null) {
      infos = snapshot.slice();
      infos.sort((a: ConnectionInfo, b: ConnectionInfo) => b.start - a.start);
    } else if (delta !== null) {
      infos = applyConnectionDelta(this.connectionInfos, delta);
    } else {
      return;
    }
    if (infos.length > MAX_CONNECTIONS) {
      infos = infos.slice(0, MAX_CONNECTIONS);
    }
    this.connectionInfos = infos;
    if (!this.uiForeground) {
      // Keep the raw connection book current (history stays lossless) but
      // defer the UI row projection/notification until return to foreground.
      this.connectionsDirty = true;
      return;
    }
    this.projectConnections();
  }

  /** Projects the raw connection book into legacy UI rows and notifies once. */
  private projectConnections(): void {
    const items: ConnectionItem[] = [];
    for (const info of this.connectionInfos) {
      items.push(toConnectionItem(info));
    }
    this.connections = items;
    this.connectionsDirty = false;
    this.notify('connections');
  }

  /**
   * stateChanged {type:'selected'} events keep the cached selections current
   * for picks made outside ProxyApi (dashboard group cycling, a controller, or
   * the core dropping a dead fallback pin), without refetching config.general.
   * Events already covered by the cached snapshot's seq are ignored.
   */
  private applySelectionEvent(event: CoreEvent): void {
    if (event.type !== 'stateChanged' || this.general === null || event.seq <= this.general.seq) {
      return;
    }
    const rec = asRecord(event.raw);
    if (rec === null) {
      return;
    }
    const change = asRecord(rec['change']);
    if (change === null || recStr(change, 'type', '') !== 'selected') {
      return;
    }
    const group = recStr(change, 'group', '');
    if (group === '') {
      return;
    }
    const proxy = recStr(change, 'proxy', '');
    if (proxy === '') {
      const next: Record<string, string> = {};
      const keys = Object.keys(this.general.selections);
      for (const k of keys) {
        if (k !== group) {
          next[k] = this.general.selections[k];
        }
      }
      this.general.selections = next;
    } else {
      this.general.selections[group] = proxy;
    }
    this.general.seq = event.seq;
  }

  private onLogEntry(entry: LogEntry): void {
    this.logs.unshift(toLogItem(entry));
    if (this.logs.length > MAX_LOGS) {
      this.logs.splice(MAX_LOGS);
    }
    // Preserve synchronous reads and clear/filter ordering, but fan out
    // once per burst instead of once per log record.
    if (this.uiForeground && this.logNotifyTimer === -1) {
      this.logNotifyTimer = setTimeout(() => {
        this.logNotifyTimer = -1;
        this.notify('logs');
      }, 100);
    }
  }

  /**
   * Re-reads config.general / rule.list/core.lastWarnings and makes sure the
   * standard live streams are subscribed (idempotent: an already-open stream
   * is kept). Called on every transition to `connected`.
   */
  async refreshAll(): Promise<void> {
    if (!this.core.isConnected()) {
      return;
    }
    const generation = ++this.refreshGeneration;
    const generalToken = ++this.generalGeneration;
    let general: GeneralState | null = null;
    try {
      general = await this.core.general();
    } catch (err) {
      // Keep the last good snapshot for this session.
    }
    if (generation !== this.refreshGeneration) {
      return;
    }
    if (general !== null && generalToken === this.generalGeneration) {
      this.general = general;
    }
    this.notify('core');
    const rules = await this.core.listRules();
    if (generation !== this.refreshGeneration) {
      return;
    }
    this.rules = rules;
    this.notify('core');
    await this.ensureStreams(generation);
    if (generation !== this.refreshGeneration) {
      return;
    }
    try {
      const warnings = await this.core.lastWarnings();
      if (generation === this.refreshGeneration) {
        this.lastWarnings = warnings;
        this.notify('core');
      }
    } catch (err) {
      // lastWarnings is optional (P7)
    }
  }

  // ConcordCore reuses an open watch by kind, even if its parameters change.
  // Drop the saved definition offline too, before handshake resubscription.
  onTrafficPreferenceChanged(): void {
    this.core.unwatch('traffic');
    if (this.role === 'ui' && this.uiForeground && this.core.isConnected()) {
      this.watchTrafficPreference().catch(() => {
        // ensureStreams retries on refresh or reconnect.
      });
    }
  }

  private async watchTrafficPreference(): Promise<void> {
    if (!this.uiForeground) {
      return;
    }
    const prefs = SettingsStore.get();
    prefs.init(this.filesDir);
    const onlyProxy = prefs.getBoolean('settings.onlyStatisticsProxy', false);
    await this.core.watchTraffic(1000, onlyProxy, false);
  }

  private async ensureStreams(generation: number): Promise<void> {
    if (generation !== this.refreshGeneration) {
      return;
    }
    try {
      await this.core.watchEngineState();
    } catch (err) {
      // optional
    }
    if (generation !== this.refreshGeneration) {
      return;
    }
    try {
      await this.core.watchProxies();
    } catch (err) {
      // optional (no config applied yet)
    }
    if (generation !== this.refreshGeneration) {
      return;
    }
    try {
      // Never replace the history stream on visibility changes. Its next
      // snapshot cannot recover connections that closed in the meantime.
      await this.core.watchConnections(false);
      if (generation === this.refreshGeneration && this.uiForeground) {
        await this.core.watchConnectionCounters();
      }
    } catch (err) {
      // optional
    }
    if (generation !== this.refreshGeneration) {
      return;
    }
    try {
      await this.core.watchLogs();
    } catch (err) {
      // optional
    }
    if (generation !== this.refreshGeneration) {
      return;
    }
    try {
      await this.watchTrafficPreference();
    } catch (err) {
      // optional
    }
    // route.watch (route stamps → AppStore.route) and events.watch
    // (delays + state → AppStore.coreEvents), as FlClash core_manager.dart.
    if (generation !== this.refreshGeneration) {
      return;
    }
    try {
      await this.core.watchRoute();
    } catch (err) {
      // optional
    }
    if (generation !== this.refreshGeneration) {
      return;
    }
    try {
      await this.core.watchEvents(true, true);
    } catch (err) {
      // optional
    }
  }

  // ---- Default-network monitor → network.update (gap 13) -------------------

  /** Low-rate extension audit, independent of UI watches. No traffic probes. */
  startTunnelMonitor(): void {
    if (this.role !== 'extension' || this.tunnelTimer !== -1) {
      return;
    }
    this.sleepBaseline = this.sleepTime();
    this.tunnelTimer = setInterval(() => this.auditTunnel(), 300000);
    try {
      const screen = commonEventManager.createSubscriberSync({
        events: [commonEventManager.Support.COMMON_EVENT_SCREEN_ON]
      });
      this.screen = screen;
      commonEventManager.subscribe(screen, (err: BusinessError) => {
        if ((!err || err.code === 0) && this.screen === screen) {
          this.onNetworkEvent();
        }
      });
    } catch {
      // Network notifications and the sparse audit remain available.
    }
    this.core.watchEngineState().catch(() => false);
    this.auditTunnel();
  }

  stopTunnelMonitor(): void {
    const screen = this.screen;
    this.screen = undefined;
    if (screen) {
      try {
        commonEventManager.unsubscribe(screen);
      } catch {
        // Subscription was unavailable.
      }
    }
    if (this.tunnelTimer !== -1) {
      clearInterval(this.tunnelTimer);
      this.tunnelTimer = -1;
    }
    this.stopNetworkMonitor();
  }

  private sleepTime(): number {
    try {
      return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false) -
        systemDateTime.getUptime(systemDateTime.TimeType.ACTIVE, false);
    } catch {
      return -1;
    }
  }

  private reconcileSleep(): void {
    if (this.tunnelTimer === -1 || !this.core.isConnected()) {
      return;
    }
    const now = this.sleepTime();
    const previous = this.sleepBaseline;
    if (now < 0 || (previous >= 0 && now - previous < 60000)) {
      return;
    }
    this.sleepBaseline = now;
    if (previous >= 0) {
      VpnDiagnostics.record('wake', [Math.floor((now - previous) / 1000)]);
      // Pin 75f4014: network.reset resets resolver connections only.
      this.core.resetNetwork().catch(() => VpnDiagnostics.record('resolverFailed'));
    }
  }

  private async auditTunnel(): Promise<void> {
    if (this.sampling || this.tunnelTimer === -1) {
      return;
    }
    this.sampling = true;
    const epoch = this.netEpoch;
    try {
      if (!this.core.isConnected()) {
        await this.core.reconnectOwner();
      }
      if (epoch !== this.netEpoch || this.tunnelTimer === -1) {
        return;
      }
      this.replayNetworkChange();
      VpnDiagnostics.record('protectTotal', [native.protectFailures(false), native.protectFailures(true)]);
      const stats = await this.core.stats('detail');
      if (epoch !== this.netEpoch || this.tunnelTimer === -1) {
        return;
      }
      const t = stats.tun;
      if (t) {
        VpnDiagnostics.record('tunSample', [t.rxPackets, t.rxDropped, t.txErrors, t.tcpActive, t.udpReplies]);
      } else {
        VpnDiagnostics.record('sampleFailed');
      }
    } catch {
      VpnDiagnostics.record('sampleFailed');
    } finally {
      this.sampling = false;
    }
  }

  startNetworkMonitor(): void {
    if (this.netMonitorStarted) {
      return;
    }
    this.netMonitorStarted = true;
    this.netEpoch++;
    this.netDirty = false;
    this.netOfflinePending = false;
    this.netRetryAttempts = 0;
    this.netReportedUplink = '';
    this.netReportedDnsKey = '';
    // Prime the reported baseline without sending; a null read (API failure)
    // leaves it empty so the first successful observation reports itself.
    const primed = this.readNetState();
    if (primed !== null) {
      this.netReportedUplink = primed.uplink;
      this.netReportedDnsKey = primed.dnsKey;
    }
    this.netRegistrationFailures = 0;
    this.registerNetwork();
  }

  private registerNetwork(): void {
    const epoch = this.netEpoch;
    const failed = (): void => {
      if (!this.netMonitorStarted || epoch !== this.netEpoch) {
        return;
      }
      const stale = this.netConn;
      this.netConn = null;
      try {
        stale?.unregister(() => {});
      } catch {
        // A failed registration may already be detached.
      }
      clearTimeout(this.netRegistrationTimer);
      const delay = Math.min(60000, 1000 * Math.pow(2, Math.min(this.netRegistrationFailures++, 6)));
      if (this.role === 'extension' && this.netRegistrationFailures <= 7) {
        VpnDiagnostics.record('netFailed', [delay]);
      }
      this.netRegistrationTimer = setTimeout(() => {
        if (epoch === this.netEpoch && this.netMonitorStarted) {
          this.registerNetwork();
        }
      }, delay);
    };
    try {
      const nc = connection.createNetConnection();
      this.netConn = nc;
      const changed = (): void => {
        if (this.netConn === nc && this.netEpoch === epoch) {
          this.onNetworkEvent();
        }
      };
      this.netAvailableCb = changed;
      this.netLostCb = (lost: connection.NetHandle): void => {
        // Even if A is back by the end of debounce, its pooled resolver
        // sockets may be stale. Ignore loss events for retired registrations.
        if (this.role === 'extension' && this.netConn === nc && this.netEpoch === epoch &&
          this.netReportedUplink.startsWith(lost.netId.toString() + ':')) {
          this.netOfflinePending = true;
        }
        changed();
      };
      this.netCapsCb = changed;
      this.netPropsCb = changed;
      nc.on('netAvailable', this.netAvailableCb);
      nc.on('netLost', this.netLostCb);
      nc.on('netCapabilitiesChange', this.netCapsCb);
      nc.on('netConnectionPropertiesChange', this.netPropsCb);
      this.netRegistrationTimer = setTimeout(failed, 10000);
      nc.register((err: BusinessError) => {
        if (this.netConn !== nc || epoch !== this.netEpoch) {
          try {
            nc.unregister(() => {});
          } catch {
            // Registration completed after timeout or teardown.
          }
          return;
        }
        if (err && err.code !== 0) {
          failed();
          return;
        }
        clearTimeout(this.netRegistrationTimer);
        this.netRegistrationTimer = -1;
        this.netRegistrationFailures = 0;
        if (this.role === 'extension') {
          VpnDiagnostics.record('netReady');
        }
        changed();
      });
    } catch {
      failed();
    }
  }

  private stopNetworkMonitor(): void {
    clearTimeout(this.netRegistrationTimer);
    this.netRegistrationTimer = -1;
    this.netMonitorStarted = false;
    this.netEpoch++;
    this.netDirty = false;
    this.netOfflinePending = false;
    this.netRetryAttempts = 0;
    if (this.netDebounceTimer !== -1) {
      clearTimeout(this.netDebounceTimer);
      this.netDebounceTimer = -1;
    }
    if (this.netRetryTimer !== -1) {
      clearTimeout(this.netRetryTimer);
      this.netRetryTimer = -1;
    }
    const nc = this.netConn;
    this.netConn = null;
    if (nc !== null) {
      try {
        nc.unregister(() => {});
      } catch {
        // Registration may not have completed.
      }
    }
  }

  private onNetworkEvent(): void {
    if (!this.netMonitorStarted) {
      return;
    }
    if (this.netDebounceTimer !== -1) {
      clearTimeout(this.netDebounceTimer);
      this.netDebounceTimer = -1;
    }
    if (this.netRetryTimer !== -1) {
      clearTimeout(this.netRetryTimer);
      this.netRetryTimer = -1;
    }
    this.netRetryAttempts = 0;
    this.netDebounceTimer = setTimeout(() => {
      this.netDebounceTimer = -1;
      if (this.tunnelTimer !== -1 && !this.core.isConnected()) {
        this.auditTunnel();
        return;
      }
      this.reportNetworkChange().catch(() => {
        // network.update failures are best effort
      });
    }, NET_REPORT_DEBOUNCE_MS);
  }

  /** Null when the SDK/query failed; an offline state returns empty strings. */
  private readNetState(): NetStateInfo | null {
    try {
      const handle: connection.NetHandle = connection.getDefaultNetSync();
      if (handle === undefined || handle.netId === 0) {
        return { uplink: '', dns: [], dnsKey: '' };
      }
      const props: connection.ConnectionProperties = connection.getConnectionPropertiesSync(handle);
      const iface = props.interfaceName !== undefined ? props.interfaceName : '';
      const uplink = handle.netId.toString() + ':' + iface;
      const dns: string[] = [];
      if (props.dnses !== undefined) {
        for (const d of props.dnses) {
          if (d.address !== undefined && d.address !== '') {
            const fam = d.family !== undefined ? d.family : 1;
            const port = d.port !== undefined ? d.port : 0;
            dns.push(dnsSocketAddress(d.address, fam, port));
          }
        }
      }
      return { uplink: uplink, dns: dns, dnsKey: dns.join(',') };
    } catch (err) {
      return null;
    }
  }

  /**
   * Reconciles the current default network with the last *successfully
   * reported* one. Serialized (one RPC in flight), retries failures with
   * bounded backoff, retains the reported baseline through offline phases
   * (A -> offline -> B is detected), and never lets an old core session's
   * reply update the baseline. Never throws.
   */
  async reportNetworkChange(): Promise<void> {
    this.netDirty = true;
    if (!this.netMonitorStarted) {
      return;
    }
    while (this.netDirty && this.netMonitorStarted) {
      if (this.netFlushRunning) {
        await new Promise<void>((resolve: () => void) => {
          this.netWaiters.push(resolve);
        });
        continue;
      }
      this.netDirty = false;
      this.netFlushRunning = true;
      try {
        await this.flushNetworkChange();
      } catch (err) {
        // best effort; retry/event/reconnect reconciles
      } finally {
        this.netFlushRunning = false;
        const waiters = this.netWaiters;
        this.netWaiters = [];
        for (const wake of waiters) {
          wake();
        }
      }
    }
  }

  private async flushNetworkChange(): Promise<void> {
    const epoch = this.netEpoch;
    this.reconcileSleep();
    const state = this.readNetState();
    if (state === null) {
      this.scheduleNetRetry(epoch);
      return;
    }
    if (state.uplink === '') {
      // Offline observation: keep the last reported baseline; the next online
      // observation is still an interface change even if it looks like A again.
      if (this.netReportedUplink !== '') {
        if (!this.netOfflinePending && this.role === 'extension') {
          VpnDiagnostics.record('netOffline');
        }
        this.netOfflinePending = true;
      }
      return;
    }
    const uplinkChanged = state.uplink !== this.netReportedUplink ||
      (this.netOfflinePending && this.netReportedUplink !== '');
    const dnsChanged = state.dns.length > 0 && state.dnsKey !== this.netReportedDnsKey;
    if (!uplinkChanged && !dnsChanged) {
      this.netRetryAttempts = 0;
      return;
    }
    if (!this.core.isConnected()) {
      // The connected hook replays from the last reported baseline.
      return;
    }
    const session = this.sessionGeneration;
    const payloadDns: string[] | null = dnsChanged ? state.dns : null;
    let ok = false;
    try {
      // interfaceChanged=true calls Engine.reset_network -> close_all_connections.
      // Preserve established tunnels even after a transient A/offline/A transition.
      ok = await this.sendNetworkUpdate(payloadDns, this.role !== 'extension' && uplinkChanged);
    } catch (err) {
      ok = false;
    }
    if (epoch !== this.netEpoch || !this.netMonitorStarted) {
      return;
    }
    if (session !== this.sessionGeneration || !this.core.isConnected()) {
      // Old session reply: never write the reported baseline. The reconnect
      // hook or a newer event re-reads and reports the current state.
      return;
    }
    if (this.role === 'extension') {
      VpnDiagnostics.record(ok ? 'netUpdate' : 'netRetry', [uplinkChanged ? 1 : 0, dnsChanged ? 1 : 0]);
    }
    if (!ok) {
      this.scheduleNetRetry(epoch);
      return;
    }
    this.netReportedUplink = state.uplink;
    if (payloadDns !== null || this.netReportedDnsKey === '') {
      this.netReportedDnsKey = state.dnsKey;
    }
    this.netOfflinePending = false;
    this.netRetryAttempts = 0;
  }

  /** Foreground/reconnect entry: gives a pending change a fresh bounded retry budget. */
  private replayNetworkChange(): void {
    if (!this.netMonitorStarted) {
      return;
    }
    this.netRetryAttempts = 0;
    if (this.netRetryTimer !== -1) {
      clearTimeout(this.netRetryTimer);
      this.netRetryTimer = -1;
    }
    this.reportNetworkChange().catch(() => {
      // network.update failures are best effort
    });
  }

  private scheduleNetRetry(epoch: number): void {
    if (!this.netMonitorStarted || epoch !== this.netEpoch) {
      return;
    }
    if (this.netRetryAttempts >= NET_RETRY_MAX_ATTEMPTS) {
      return;
    }
    const delay = Math.min(NET_RETRY_BASE_MS * Math.pow(2, this.netRetryAttempts), NET_RETRY_MAX_MS);
    this.netRetryAttempts++;
    if (this.netRetryTimer !== -1) {
      clearTimeout(this.netRetryTimer);
    }
    this.netRetryTimer = setTimeout(() => {
      this.netRetryTimer = -1;
      if (epoch !== this.netEpoch || !this.netMonitorStarted) {
        return;
      }
      this.reportNetworkChange().catch(() => {
        // network.update failures are best effort
      });
    }, delay);
  }

  /**
   * `network.update` wrapper (schema: NetworkUpdateParams {dnsServers?: string[],
   * interfaceChanged: boolean}). Guarded on the core connection; returns true
   * when the RPC was sent and accepted.
   */
  async sendNetworkUpdate(dnsServers: string[] | null, interfaceChanged: boolean): Promise<boolean> {
    if (!this.core.isConnected()) {
      return false;
    }
    try {
      const p = new Params();
      if (dnsServers !== null && dnsServers.length > 0) {
        p.set('dnsServers', dnsServers);
      }
      p.set('interfaceChanged', interfaceChanged);
      await this.core.request('network.update', p.build());
      this.networkUpdatesSent++;
      return true;
    } catch (err) {
      return false;
    }
  }

  // ---- Memory pressure (core.setPressure, gap 15) --------------------------

  /**
   * `core.setPressure {level}` wrapper. HarmonyOS has no public memory-pressure
   * callback for third-party apps (no resourceManager/ability memoryLevel
   * event in the public SDK), so callers (DeveloperPage, tests) drive it.
   * level is clamped to 0..3 as the pinned core does (1 scripts, 2 bodies,
   * 3 interception; held 60 s).
   */
  async sendPressure(level: number): Promise<boolean> {
    if (!this.core.isConnected()) {
      return false;
    }
    let lvl = Math.round(level);
    if (!isFinite(lvl) || lvl < 0) {
      lvl = 0;
    } else if (lvl > 3) {
      lvl = 3;
    }
    try {
      await this.core.request('core.setPressure', new Params().set('level', lvl).build());
      return true;
    } catch (err) {
      return false;
    }
  }

  // ---- Core watch state getters (route.watch / events.watch, gap 14) --------

  /** Latest route.watch stamp (null until the first snapshot/event). */
  latestRoute(): RouteStamp | null {
    return this.route;
  }

  /** Newest-first core events from events.watch (delays + state), capped at MAX_CORE_EVENTS. */
  recentCoreEvents(): CoreEvent[] {
    return this.coreEvents;
  }

  /** Dashboard memory widget helper (core.stats {view}). */
  async fetchStats(view?: string): Promise<CoreStats> {
    return await this.core.stats(view);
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
      try {
        const response = await request.request(url, {
          method: http.RequestMethod.GET,
          expectDataType: http.HttpDataType.STRING,
          connectTimeout: 15000,
          readTimeout: 20000
        });
        if (response.responseCode >= 200 && response.responseCode < 300) {
          return typeof response.result === 'string' ? response.result as string : JSON.stringify(response.result);
        }
        return null;
      } finally {
        request.destroy();
      }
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

  /**
   * Applies an accepted proxy.select to the cached general selections without
   * an extra config.general RPC. Bumping generalGeneration also fences any
   * older in-flight snapshot from overwriting this local pick.
   */
  recordLocalSelection(group: string, proxy: string): void {
    if (this.general === null || group === '') {
      return;
    }
    if (proxy === '') {
      const next: Record<string, string> = {};
      const keys = Object.keys(this.general.selections);
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        if (k !== group) {
          next[k] = this.general.selections[k];
        }
      }
      this.general.selections = next;
    } else {
      this.general.selections[group] = proxy;
    }
    this.generalGeneration++;
  }

  /**
   * Re-reads config.general only (selections + settings), keeping the snapshot
   * fence so an older reply cannot overwrite a newer one. Used when no cached
   * snapshot exists yet (cold/offline UI) and by explicit refreshes.
   */
  async refreshGeneral(): Promise<boolean> {
    if (!this.core.isConnected()) {
      return false;
    }
    const session = this.sessionGeneration;
    const token = ++this.generalGeneration;
    const general: GeneralState | null = await this.core.general();
    if (general === null || session !== this.sessionGeneration || token !== this.generalGeneration) {
      return false;
    }
    this.general = general;
    this.notify('core');
    return true;
  }

  /**
   * Selections sent with config.apply: the picks the core reported (an empty
   * map is authoritative after a clear), else the watch state's `now` while no
   * general snapshot is cached yet.
   */
  private currentSelection(): Record<string, Object> {
    const selection: Record<string, Object> = {};
    if (this.general !== null) {
      const keys = Object.keys(this.general.selections);
      for (const k of keys) {
        selection[k] = this.general.selections[k];
      }
      return selection;
    }
    for (const g of this.proxyState.groups) {
      if (g.now !== undefined && g.now !== '') {
        selection[g.name] = g.now;
      }
    }
    return selection;
  }

  /** Selects + applies a profile through the connected core (UI path). */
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
    const session = this.sessionGeneration;
    try {
      await this.core.applyConfig(item.path, this.currentSelection());
      if (session !== this.sessionGeneration) {
        return false;
      }
      this.lastApplyError = '';
      await this.refreshAll();
      return session === this.sessionGeneration;
    } catch (err) {
      if (session !== this.sessionGeneration) {
        return false;
      }
      this.lastApplyError = err instanceof Error ? err.message : 'apply failed';
      this.notify();
      return false;
    }
  }

  /** Legacy whole-file path. VPN startup must never bypass a failed recipe. */
  async applySelectedForCore(): Promise<boolean> {
    if (this.role === 'extension') {
      this.lastApplyError = 'The VPN extension requires recipe support';
      return false;
    }
    const item = this.profiles.find((p: ProfileItem) => p.id === this.selectedProfileId);
    if (item === undefined) {
      return false;
    }
    if (!this.core.isConnected()) {
      return false;
    }
    try {
      // Seed `general` first so `currentSelection()` sends the picks the core
      // kept in its saved header (GeneralState.selections) instead of {}.
      const general = await this.core.general();
      if (general !== null) {
        this.generalGeneration++;
        this.general = general;
      }
      await this.core.applyConfig(item.path, this.currentSelection());
      this.lastApplyError = '';
      return true;
    } catch (err) {
      this.lastApplyError = err instanceof Error ? err.message : 'apply failed';
      return false;
    }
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
