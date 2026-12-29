/**
 * DashboardState (WS6) — reactive state for the configurable dashboard.
 *
 * Owns:
 *   - the persisted widget layout + card prefs (filesDir/dashboard.json):
 *       slots[] (ordered widget ids), statusCardStyle (classic|bloom),
 *       statusCardExitAddress, memoryTrend, hideIp
 *     (FlClash appSettingProvider dashboardWidgets / statusCardStyle /
 *      statusCardExitAddress / memoryTrend / hideIp)
 *   - the probe results the widgets show, refreshed on core connect and on a
 *     light timer while the dashboard is attached:
 *       probe.outboundIp → outboundInfo (IpInfo: address + country code)
 *       probe.services   → services (ServiceCheck[])
 *       core.stats       → stats + memoryTrendPoints (last 40 samples)
 *       mitm.certificate / mitm.moduleStatus → mitmCert / mitmModules
 *       mesh.status      → mesh (fallback when AppStore.meshStatus is null)
 *       @ohos.net.connection → localIp (intranet IPv4 addresses)
 *
 * Registered once via DashboardState.ensure() (components/DashboardView.ets).
 * Never edits AppStore.ets — uses the FeatureState hook (ARCHITECTURE §6.2).
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { connection } from '@kit.NetworkKit';
import { AppStore } from '../AppStore';
import { ConcordCore, Params } from '../ConcordCore';
import { CoreStats, isEngineRunning, MeshStatus, parseMeshStatus, RouteStamp } from '../models/CoreModels';
import {
  DASHBOARD_WIDGETS,
  DEFAULT_DASHBOARD_SLOTS,
  DashboardWidgetDef,
  IpInfo,
  isKnownWidget,
  MitmCertificateInfo,
  MitmModuleSummary,
  normalizeSlots,
  OutboundIpResult,
  parseIpInfo,
  ServiceCheck,
  WIDGET_CONNECTION_STATS,
  WIDGET_MEMORY_INFO,
  WIDGET_CURRENT_OUTBOUND,
  WIDGET_INTRANET_IP,
  WIDGET_MITM_STATUS,
  WIDGET_SERVICE_STATUS,
  WIDGET_TAILNET_STATUS,
  WIDGET_USAGE_TODAY
} from '../models/DashboardModels';
import { FeatureHost, FeatureState } from './FeatureState';
import { OUTBOUND_IP_TIMEOUT_MS, ProbeApi, probeApi, PROBE_DIRECT, PROBE_ROUTED, SERVICES_TIMEOUT_MS } from '../ProbeApi';

const TICK_MS: number = 2000;
const STATS_EVERY_TICKS: number = 1;
const OUTBOUND_EVERY_TICKS: number = 15;
const NET_EVERY_TICKS: number = 10;
const MESH_EVERY_TICKS: number = 15;
const MITM_EVERY_TICKS: number = 30;
const MAX_TREND_POINTS: number = 40;

// ArkUI tracks the revision argument at each render site. The stores themselves
// are plain singletons, so reading their fields alone does not update a card.
export function cardStore(_revision: number): AppStore {
  return AppStore.get();
}

class DashboardPrefs {
  slots: string[] = DEFAULT_DASHBOARD_SLOTS.slice();
  statusCardStyle: string = 'bloom';
  statusCardExitAddress: boolean = true;
  memoryTrend: boolean = false;
  hideIp: boolean = false;
}

export class DashboardState extends FeatureState {
  readonly key: string = 'dashboard';

  private static instance: DashboardState | null = null;

  /** Registers the feature once (idempotent) and returns the shared state. */
  static ensure(): DashboardState {
    if (DashboardState.instance !== null) {
      return DashboardState.instance;
    }
    const existing = AppStore.get().getFeature('dashboard');
    if (existing !== null && existing instanceof DashboardState) {
      DashboardState.instance = existing as DashboardState;
      return DashboardState.instance;
    }
    const created = new DashboardState();
    DashboardState.instance = created;
    AppStore.get().registerFeature(created);
    return created;
  }

  static peek(_revision: number = 0): DashboardState | null {
    return DashboardState.instance;
  }

  // ---- persisted layout / card prefs ----------------------------------------
  slots: string[] = DEFAULT_DASHBOARD_SLOTS.slice();
  statusCardStyle: string = 'bloom';
  statusCardExitAddress: boolean = true;
  memoryTrend: boolean = false;
  hideIp: boolean = false;
  private loaded: boolean = false;

  // ---- probe state ----------------------------------------------------------
  outboundInfo: IpInfo | null = null;
  outboundError: string = '';
  outboundLoading: boolean = false;
  outboundDelay: number = 0;
  outboundChains: string[] = [];
  outboundAt: number = 0;
  outboundReused: boolean = false;

  services: ServiceCheck[] = [];
  servicesLoading: boolean = false;
  servicesAt: number = 0;
  servicesError: string = '';

  stats: CoreStats | null = null;
  statsAt: number = 0;
  memoryTrendPoints: number[] = [];

  mitmCert: MitmCertificateInfo | null = null;
  mitmModules: MitmModuleSummary[] = [];
  mitmLoaded: boolean = false;
  mitmError: string = '';

  mesh: MeshStatus | null = null;
  meshError: string = '';

  localIp: string = '';
  localIps: string[] = [];
  localIpAt: number = 0;

  // ---- internals ------------------------------------------------------------
  private host: FeatureHost | null = null;
  private api: ProbeApi = probeApi();
  private timerId: number = -1;
  private foreground: boolean = true;
  private pendingConnect: boolean = false;
  private viewVisible: boolean = true;
  private ticks: number = 0;
  private busyOutbound: boolean = false;
  private busyServices: boolean = false;
  private busyStats: boolean = false;
  private busyMitm: boolean = false;
  private busyMesh: boolean = false;
  private busyNet: boolean = false;
  private outboundRoute: string = '';
  private lastRouteKey: string = '';
  private session: number = 0;
  private outboundRequest: number = 0;

  attach(host: FeatureHost): void {
    this.host = host;
    this.api = new ProbeApi(host.core);
    this.ensureLoaded();
  }

  onForegroundChanged(active: boolean): void {
    this.foreground = active;
    this.syncSampling();
  }

  setViewVisible(visible: boolean): void {
    this.viewVisible = visible;
    this.syncSampling();
  }

  private syncSampling(): void {
    if (!this.foreground || !this.viewVisible || this.host === null || !this.coreConnected()) {
      this.stopTimer();
    } else if (this.pendingConnect) {
      this.onCoreConnected();
    } else if (this.timerId < 0) {
      this.ensureTimer();
      this.tick();
      if (this.visible(WIDGET_INTRANET_IP) && Date.now() - this.localIpAt >= NET_EVERY_TICKS * TICK_MS) {
        this.refreshLocalIp();
      }
    }
  }

  private stopTimer(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private needsStats(): boolean {
    return this.visible(WIDGET_MEMORY_INFO) || this.visible(WIDGET_CONNECTION_STATS);
  }

  ensureTimer(): void {
    if (this.timerId < 0 && this.foreground && this.viewVisible && this.host !== null && this.coreConnected()) {
      this.timerId = setInterval(() => {
        this.tick();
      }, TICK_MS);
    }
  }

  onCoreConnected(): void {
    this.ensureLoaded();
    this.pendingConnect = !this.foreground || !this.viewVisible;
    if (this.pendingConnect) {
      return;
    }
    this.ensureTimer();
    this.lastRouteKey = this.routeKey();
    this.sampleStats();
    if (this.visible(WIDGET_INTRANET_IP)) {
      this.refreshLocalIp();
    }
    if (this.statusCardExitAddress && this.running()) {
      this.refreshOutbound(true);
    }
    if (this.visible(WIDGET_MITM_STATUS)) {
      this.refreshMitm();
    }
    if (this.visible(WIDGET_SERVICE_STATUS)) {
      this.refreshServices();
    }
    if (this.visible(WIDGET_TAILNET_STATUS)) {
      this.refreshMesh();
    }
  }

  private invalidateOutbound(): void {
    this.outboundRequest++;
    this.busyOutbound = false;
    this.outboundLoading = false;
    this.outboundInfo = null;
    this.outboundError = '';
    this.outboundRoute = '';
    this.outboundChains = [];
    this.outboundDelay = 0;
    this.outboundReused = false;
    this.outboundAt = 0;
  }

  onCoreDisconnected(): void {
    this.stopTimer();
    this.lastRouteKey = '';
    this.session++;
    this.invalidateOutbound();
    this.busyServices = false;
    this.servicesLoading = false;
    this.services = [];
    this.servicesAt = 0;
    this.servicesError = '';
    this.busyStats = false;
    this.stats = null;
    this.statsAt = 0;
    this.memoryTrendPoints = [];
    this.busyMesh = false;
    this.mesh = null;
    this.meshError = '';
    this.busyMitm = false;
    this.mitmCert = null;
    this.mitmModules = [];
    this.mitmLoaded = false;
    this.mitmError = '';
    this.render();
  }

  dispose(): void {
    if (DashboardState.instance === this) {
      DashboardState.instance = null;
    }
    this.host = null;
    this.onCoreDisconnected();
  }

  // ---- persistence ----------------------------------------------------------

  private prefsPath(): string {
    let dir: string = this.host !== null ? this.host.filesDir : '';
    if (dir === '') {
      dir = AppStore.get().filesDir;
    }
    if (dir === '') {
      return '';
    }
    return dir + '/dashboard.json';
  }

  private ensureLoaded(): void {
    if (this.loaded) {
      return;
    }
    const path: string = this.prefsPath();
    if (path === '') {
      return;
    }
    try {
      if (!fs.accessSync(path)) {
        this.loaded = true;
        return;
      }
      const text: string = fs.readTextSync(path);
      const parsed = JSON.parse(text) as DashboardPrefs;
      if (parsed !== null && parsed !== undefined) {
        this.slots = Array.isArray(parsed.slots) ? normalizeSlots(parsed.slots) : DEFAULT_DASHBOARD_SLOTS.slice();
        const style: string = parsed.statusCardStyle === 'classic' ? 'classic' : 'bloom';
        this.statusCardStyle = style;
        this.statusCardExitAddress = parsed.statusCardExitAddress !== false;
        this.memoryTrend = parsed.memoryTrend === true;
        this.hideIp = parsed.hideIp === true;
      }
    } catch (err) {
      // corrupt prefs: keep defaults, rewrite on next change
    }
    this.loaded = true;
  }

  private persist(): void {
    const path: string = this.prefsPath();
    if (path === '') {
      return;
    }
    const prefs = new DashboardPrefs();
    prefs.slots = this.slots.slice();
    prefs.statusCardStyle = this.statusCardStyle;
    prefs.statusCardExitAddress = this.statusCardExitAddress;
    prefs.memoryTrend = this.memoryTrend;
    prefs.hideIp = this.hideIp;
    try {
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      try {
        fs.writeSync(file.fd, JSON.stringify(prefs));
      } finally {
        fs.closeSync(file);
      }
    } catch (err) {
      // best effort: layout stays in memory for this session
    }
  }

  private render(): void {
    if (this.host !== null) {
      this.host.requestRender('dashboard');
    }
  }

  // ---- layout operations (FlClash edit page + slot sheet) --------------------

  visible(id: string): boolean {
    return this.slots.indexOf(id) >= 0;
  }

  addWidget(id: string): void {
    if (!isKnownWidget(id) || this.slots.indexOf(id) >= 0) {
      return;
    }
    this.slots.push(id);
    this.persist();
    this.onLayoutChanged(id);
    this.render();
  }

  removeWidget(id: string): void {
    if (id === WIDGET_CURRENT_OUTBOUND) {
      return;
    }
    const at: number = this.slots.indexOf(id);
    if (at < 0) {
      return;
    }
    this.slots.splice(at, 1);
    this.persist();
    this.render();
  }

  /** Swaps a card with its neighbour (delta -1 up, +1 down). */
  moveWidget(index: number, delta: number): void {
    const to: number = index + delta;
    if (index < 0 || index >= this.slots.length || to < 0 || to >= this.slots.length) {
      return;
    }
    const tmp: string = this.slots[index];
    this.slots[index] = this.slots[to];
    this.slots[to] = tmp;
    this.persist();
    this.render();
  }

  /** Slot sheet: puts `id` at `index` (swapping when `id` already lives elsewhere). */
  replaceWidget(index: number, id: string): void {
    if (index < 0 || index >= this.slots.length || !isKnownWidget(id)) {
      return;
    }
    const existing: number = this.slots.indexOf(id);
    if (existing === index) {
      return;
    }
    const previous: string = this.slots[index];
    if (previous === WIDGET_CURRENT_OUTBOUND && existing < 0) {
      return;
    }
    this.slots[index] = id;
    if (existing >= 0) {
      this.slots[existing] = previous;
    }
    this.persist();
    this.onLayoutChanged(id);
    this.render();
  }

  resetLayout(): void {
    this.slots = DEFAULT_DASHBOARD_SLOTS.slice();
    this.persist();
    this.render();
  }

  /** Widgets that are not on the dashboard yet (slot sheet candidates). */
  addableWidgets(): string[] {
    const out: string[] = [];
    for (const def of DASHBOARD_WIDGETS) {
      if (this.slots.indexOf(def.id) < 0) {
        out.push(def.id);
      }
    }
    return out;
  }

  private onLayoutChanged(id: string): void {
    // A card just added fetches its own data once.
    if (id === WIDGET_MEMORY_INFO || id === WIDGET_CONNECTION_STATS) {
      this.sampleStats();
    } else if (id === WIDGET_SERVICE_STATUS) {
      this.refreshServices();
    } else if (id === WIDGET_TAILNET_STATUS) {
      this.refreshMesh();
    } else if (id === WIDGET_MITM_STATUS) {
      this.refreshMitm();
    } else if (id === WIDGET_INTRANET_IP) {
      this.refreshLocalIp();
    } else if (id === WIDGET_USAGE_TODAY) {
      UsageBridge.kick();
    }
  }

  // ---- card prefs -----------------------------------------------------------

  setStatusCardStyle(style: string): void {
    const next: string = style === 'classic' ? 'classic' : 'bloom';
    if (next === this.statusCardStyle) {
      return;
    }
    this.statusCardStyle = next;
    this.persist();
    this.render();
  }

  setStatusCardExitAddress(value: boolean): void {
    if (value === this.statusCardExitAddress) {
      return;
    }
    this.statusCardExitAddress = value;
    this.persist();
    if (!value) {
      this.invalidateOutbound();
    } else if (this.running()) {
      this.refreshOutbound(true);
    }
    this.render();
  }

  setMemoryTrend(value: boolean): void {
    if (value === this.memoryTrend) {
      return;
    }
    this.memoryTrend = value;
    this.persist();
    this.render();
  }

  setHideIp(value: boolean): void {
    if (value === this.hideIp) {
      return;
    }
    this.hideIp = value;
    this.persist();
    this.render();
  }

  // ---- probes ---------------------------------------------------------------

  private coreConnected(): boolean {
    return AppStore.get().coreState === 'connected';
  }

  private running(): boolean {
    return AppStore.get().vpnActive || isEngineRunning(AppStore.get().engineStatus);
  }

  private routeKey(): string {
    const route: RouteStamp | null = AppStore.get().route;
    if (!this.running()) {
      return '';
    }
    return route === null ? 'running' : route.epoch.toString() + ':' + route.version.toString() + ':' + route.running.toString();
  }

  /** Exit-address probe (probe.outboundIp through the rules outbound). */
  async refreshOutbound(force: boolean = true): Promise<void> {
    if (this.busyOutbound || !this.coreConnected()) {
      return;
    }
    const request: number = ++this.outboundRequest;
    this.busyOutbound = true;
    this.outboundError = '';
    this.outboundLoading = true;
    this.render();
    try {
      const reuse: string = force || this.outboundInfo === null ? '' : this.outboundRoute;
      const result: OutboundIpResult | null = await this.api.outboundIp(PROBE_ROUTED, OUTBOUND_IP_TIMEOUT_MS, reuse);
      if (request !== this.outboundRequest) {
        return;
      }
      if (result === null) {
        this.outboundError = 'failed';
        this.outboundInfo = null;
      } else {
        this.outboundRoute = result.route;
        this.outboundDelay = result.delay;
        this.outboundChains = result.chains.slice();
        this.outboundAt = Date.now();
        this.outboundReused = result.reused;
        if (result.reused && this.outboundInfo !== null) {
          this.outboundError = '';
        } else if (result.hasError || result.body === '') {
          this.outboundError = result.error !== '' ? result.error : 'failed';
          this.outboundInfo = null;
        } else {
          const info: IpInfo | null = parseIpInfo(result.url, result.body);
          if (info === null) {
            this.outboundError = 'failed';
            this.outboundInfo = null;
          } else {
            this.outboundInfo = info;
            this.outboundError = '';
          }
        }
      }
    } catch (err) {
      if (request !== this.outboundRequest) {
        return;
      }
      const kind: string = ProbeApi.kindOf(err);
      this.outboundError = kind === 'unsupported' ? 'unsupported' : 'failed';
      this.outboundInfo = null;
    }
    this.busyOutbound = false;
    this.outboundLoading = false;
    this.render();
  }

  /** probe.services — every service target through the rules outbound. */
  async refreshServices(): Promise<void> {
    if (this.busyServices || !this.coreConnected()) {
      return;
    }
    const session: number = this.session;
    const route: string = this.lastRouteKey;
    this.busyServices = true;
    this.servicesLoading = true;
    this.servicesError = '';
    this.render();
    try {
      const proxy: string = this.running() ? PROBE_ROUTED : PROBE_DIRECT;
      const items: ServiceCheck[] = await this.api.services(proxy, [], SERVICES_TIMEOUT_MS);
      if (session !== this.session) {
        return;
      }
      if (route === this.lastRouteKey) {
        this.services = items;
        this.servicesAt = Date.now();
      }
    } catch (err) {
      if (session !== this.session) {
        return;
      }
      if (route === this.lastRouteKey) {
        this.servicesError = ProbeApi.kindOf(err);
      }
    }
    this.busyServices = false;
    this.servicesLoading = false;
    // Coalesce route changes during a batch into one follow-up probe.
    if (this.foreground && this.viewVisible && route !== this.lastRouteKey && this.visible(WIDGET_SERVICE_STATUS)) {
      this.refreshServices();
    } else {
      this.render();
    }
  }

  private async sampleStats(): Promise<void> {
    if (this.busyStats || !this.coreConnected()) {
      return;
    }
    const session: number = this.session;
    this.busyStats = true;
    try {
      const stats: CoreStats = await this.api.stats('summary');
      if (session !== this.session) {
        return;
      }
      this.stats = stats;
      this.statsAt = Date.now();
      if (stats.rss > 0 || stats.memoryBytes !== undefined) {
        const bytes: number = stats.memoryBytes !== undefined ? stats.memoryBytes : stats.rss;
        this.memoryTrendPoints.push(bytes);
        if (this.memoryTrendPoints.length > MAX_TREND_POINTS) {
          this.memoryTrendPoints.splice(0, this.memoryTrendPoints.length - MAX_TREND_POINTS);
        }
      }
      this.render();
    } catch (err) {
      if (session !== this.session) {
        return;
      }
      // stats stay as they were
    }
    this.busyStats = false;
  }

  async refreshMitm(): Promise<void> {
    if (this.busyMitm || !this.coreConnected()) {
      return;
    }
    const session: number = this.session;
    this.busyMitm = true;
    try {
      const cert: MitmCertificateInfo | null = await this.api.mitmCertificate();
      if (session !== this.session) {
        return;
      }
      const modules: MitmModuleSummary[] = await this.api.mitmModules();
      if (session !== this.session) {
        return;
      }
      this.mitmCert = cert;
      this.mitmModules = modules;
      this.mitmLoaded = true;
      this.mitmError = '';
    } catch (err) {
      if (session !== this.session) {
        return;
      }
      const kind: string = ProbeApi.kindOf(err);
      this.mitmError = kind;
      if (kind === 'unsupported') {
        // core built without MITM: show the degraded state, not an error loop
        this.mitmCert = null;
        this.mitmModules = [];
        this.mitmLoaded = true;
      }
    }
    this.busyMitm = false;
    this.render();
  }

  async refreshMesh(): Promise<void> {
    if (this.busyMesh || !this.coreConnected()) {
      return;
    }
    const session: number = this.session;
    this.busyMesh = true;
    try {
      const raw: Object | null = await this.api.meshStatus();
      if (session !== this.session) {
        return;
      }
      const status: MeshStatus | null = parseMeshStatus(raw);
      if (status !== null) {
        this.mesh = status;
        this.meshError = '';
      }
    } catch (err) {
      if (session !== this.session) {
        return;
      }
      const kind: string = ProbeApi.kindOf(err);
      this.meshError = kind;
    }
    this.busyMesh = false;
    this.render();
  }

  /** Local interface IPv4 addresses (@ohos.net.connection; intranet IP widget). */
  async refreshLocalIp(): Promise<void> {
    if (this.busyNet) {
      return;
    }
    this.busyNet = true;
    const found: string[] = [];
    try {
      const handle: connection.NetHandle = connection.getDefaultNetSync();
      if (handle.netId !== 0) {
        const props: connection.ConnectionProperties = connection.getConnectionPropertiesSync(handle);
        for (const link of props.linkAddresses) {
          const family: number = link.address.family !== undefined ? link.address.family : 1;
          if (family === 1 && link.address.address !== '') {
            found.push(link.address.address);
          }
        }
      }
    } catch (err) {
      // no permission / no network: leave empty
    }
    const changed = this.localIps.join(',') !== found.join(',');
    this.localIps = found;
    this.localIp = found.length > 0 ? found[0] : '';
    this.localIpAt = Date.now();
    this.busyNet = false;
    if (changed) {
      this.render();
    }
  }

  async setMode(mode: string): Promise<void> {
    const store: AppStore = AppStore.get();
    if (store.coreState !== 'connected') {
      return;
    }
    await store.core.patchConfig(new Params().set('mode', mode).build());
    await store.refreshAll();
    this.render();
  }

  async resetTraffic(): Promise<void> {
    const store: AppStore = AppStore.get();
    if (store.coreState !== 'connected') {
      return;
    }
    try {
      await store.core.request('traffic.reset', new Params().build());
    } catch (err) {
      // ignore: totals stay until the next successful reset
    }
    this.render();
  }

  /** Mode from config.general ('rule' | 'global' | 'direct'). */
  mode(): string {
    const general = AppStore.get().general;
    if (general === null) {
      return 'rule';
    }
    return general.mode;
  }

  // ---- timer ----------------------------------------------------------------

  private tick(): void {
    if (!this.foreground || !this.viewVisible) {
      return;
    }
    this.ticks++;
    this.ensureLoaded();
    if (!this.coreConnected()) {
      return;
    }
    // A route change supersedes even an in-flight lookup. Never display an
    // address from the previous route while waiting for the new result.
    const key: string = this.routeKey();
    if (key !== this.lastRouteKey) {
      this.lastRouteKey = key;
      this.services = [];
      this.servicesAt = 0;
      this.servicesError = '';
      if (this.visible(WIDGET_SERVICE_STATUS)) {
        this.refreshServices();
      }
      this.invalidateOutbound();
      if (key !== '' && this.statusCardExitAddress) {
        this.refreshOutbound(true);
      } else {
        this.render();
      }
    }
    if (this.ticks % STATS_EVERY_TICKS === 0 && this.needsStats()) {
      this.sampleStats();
    }
    if (this.ticks % NET_EVERY_TICKS === 0 && this.visible(WIDGET_INTRANET_IP)) {
      this.refreshLocalIp();
    }
    if (this.ticks % OUTBOUND_EVERY_TICKS === 0 && this.statusCardExitAddress
      && this.running() && this.visible(WIDGET_CURRENT_OUTBOUND) && this.outboundInfo === null && !this.busyOutbound) {
      // keep retrying a failed lookup (e.g. engine not running yet)
      this.refreshOutbound(true);
    }
    if (this.ticks % MESH_EVERY_TICKS === 0 && this.visible(WIDGET_TAILNET_STATUS)) {
      this.refreshMesh();
    }
    if (this.ticks % MITM_EVERY_TICKS === 0 && this.mitmError !== 'unsupported' && this.visible(WIDGET_MITM_STATUS)) {
      this.refreshMitm();
    }
    if (this.visible(WIDGET_CURRENT_OUTBOUND) && isEngineRunning(AppStore.get().engineStatus)) {
      // Refresh the StatusCard's elapsed time on the existing foreground/visible
      // tick; no additional timer is created and it stops with the dashboard.
      this.render();
    }
  }
}

/**
 * Loose coupling to the usage store (UsageState.ensure().collectNow()) without
 * importing it here in a cycle. components/dashboard/register.ets installs the
 * real hook at startup.
 */
export class UsageBridge {
  private static hook: (() => void) | null = null;

  static install(hook: () => void): void {
    UsageBridge.hook = hook;
  }

  static kick(): void {
    if (UsageBridge.hook !== null) {
      UsageBridge.hook();
    }
  }
}
