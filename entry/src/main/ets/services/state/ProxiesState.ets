/**
 * ProxiesState — WS4 feature state for the Proxies page (FeatureState('proxies')).
 *
 * Registered once via AppStore.registerFeature(new ProxiesState())
 * (ensureProxiesState() below is the idempotent entry every Proxies component
 * calls). It owns:
 *   - the reduced proxy.watch state (ProxyGroups snapshot + ProxyDelta, fed by
 *     ConcordCore.onProxies → the same sink the AppStore uses) and the UI
 *     projection `proxyGroupsToUi` (hidden groups dropped);
 *   - ProxiesStyleProps (FlClash prefs: type/sortType/layout/iconStyle/
 *     cardType/hideTimeoutProxies) persisted in SettingsStore under `proxies.*`;
 *   - per-node delay results (Map name → ms, -1 timeout, -2 failure) seeded
 *     from proxy.states history on connect and updated by delay.test /
 *     the delay.run batch stream (ConcordCore.onDelayRun);
 *   - in-flight test markers (single node and group batches), unfold set,
 *     active group, search text.
 *
 * Every mutation bumps `revision` and calls host.requestRender() so views
 * subscribed through AppStore.subscribe() mirror `revision` into their own
 * @State and re-read the fields (see ProxiesView / ProxiesTabView /
 * ProxiesListView / ProvidersPanel).
 */
import { AppStore } from '../AppStore';
import { FeatureHost, FeatureState } from './FeatureState';
import { SettingsStore } from '../SettingsStore';
import { OverrideState } from './OverrideState';
import { K, Strings } from '../Strings';
import { ProxyApi, rpcErrorMessage } from '../ProxyApi';
import {
  DelayRunEvent,
  DelayResult,
  GroupInfo,
  NodeInfo,
  ProxyGroup,
  ProxyGroups,
  ProxyNode,
  ProxyState
} from '../Models';
import { emptyProxyGroups, proxyGroupsToUi } from '../models/CoreModels';
import {
  DEFAULT_DELAY_TIMEOUT,
  DEFAULT_DELAY_URL,
  DelaySettings,
  ProxiesStyleProps,
  cloneProxiesStyle,
  defaultProxiesStyle,
  latestHistoryDelay,
  normalizeProxiesStyle,
  normalizeTimeoutMs
} from '../models/ProxyModels';

// SettingsStore keys (flat dotted, same style as theme.* / locale).
const PREF_TYPE: string = 'proxies.type';
const PREF_SORT: string = 'proxies.sortType';
const PREF_LAYOUT: string = 'proxies.layout';
const PREF_ICON_STYLE: string = 'proxies.iconStyle';
const PREF_CARD_TYPE: string = 'proxies.cardType';
const PREF_HIDE_TIMEOUT: string = 'proxies.hideTimeoutProxies';

/**
 * Returns the singleton ProxiesState, registering it with AppStore on first
 * use (idempotent per AppStore key 'proxies').
 */
export function ensureProxiesState(): ProxiesState {
  const store: AppStore = AppStore.get();
  const existing: FeatureState | null = store.getFeature('proxies');
  if (existing !== null) {
    return existing as ProxiesState;
  }
  const created: ProxiesState = new ProxiesState();
  store.registerFeature(created);
  return created;
}

export class ProxiesState extends FeatureState {
  readonly key: string = 'proxies';
  private host: FeatureHost | null = null;

  /** Core session connected (proxy.watch stream live). */
  connected: boolean = false;
  /** Raw reduced proxy.watch state (snapshot + deltas). */
  proxyState: ProxyGroups = emptyProxyGroups();
  /** Visible groups in wire order (GroupInfo.hidden dropped), UI projection. */
  groups: ProxyGroup[] = [];
  /** Bumped on every change; views mirror it into @State / @Prop rev. */
  revision: number = 0;

  style: ProxiesStyleProps = defaultProxiesStyle();
  activeGroup: string = '';
  searchText: string = '';
  /** Unfolded group names (list view). */
  unfoldNames: string[] = [];

  /** Batch delay.run in flight. */
  delayRunning: boolean = false;
  /** Display label of the running batch: 'all', 'group', 'node'. */
  delayRunLabel: string = '';
  /** Last RPC error text ('' when none). */
  lastMessage: string = '';

  private groupSet: Set<string> = new Set<string>();
  private nodeType: Map<string, string> = new Map<string, string>();
  private nodeProvider: Map<string, string> = new Map<string, string>();
  private delays: Map<string, number> = new Map<string, number>();
  private testing: Set<string> = new Set<string>();
  private testingGroups: Set<string> = new Set<string>();
  private unfoldSet: Set<string> = new Set<string>();
  private unfoldSeeded: boolean = false;

  // ---- FeatureState -------------------------------------------------------

  attach(host: FeatureHost): void {
    this.host = host;
    this.loadStyle();
    this.applyState(host.core.getProxyState());
    this.connected = host.core.isConnected();
    host.core.onProxies((state: ProxyGroups) => {
      this.applyState(state);
      this.render();
    });
    host.core.onDelayRun((event: DelayRunEvent) => {
      this.onDelayRunEvent(event);
    });
  }

  onCoreConnected(): void {
    this.connected = true;
    if (this.host !== null) {
      this.applyState(this.host.core.getProxyState());
    }
    this.render();
    this.refreshStates().catch(() => {
      // proxy.states is best-effort seeding; local tests still update delays
    });
  }

  onCoreDisconnected(): void {
    this.connected = false;
    this.testing.clear();
    this.testingGroups.clear();
    this.delayRunning = false;
    this.delayRunLabel = '';
    if (this.host !== null) {
      // Drop the delay.run watch definition too, otherwise ConcordCore would
      // re-open it on the next handshake and re-run the whole batch.
      this.host.core.unwatch('delayRun');
    }
    this.render();
  }

  dispose(): void {
    this.host = null;
  }

  // ---- state reduction ----------------------------------------------------

  private applyState(state: ProxyGroups): void {
    this.proxyState = state;
    const ui: ProxyGroup[] = proxyGroupsToUi(state);
    this.groupSet.clear();
    for (const g of state.groups) {
      this.groupSet.add(g.name);
    }
    const visible: ProxyGroup[] = [];
    for (const g of ui) {
      if (g.hidden !== true) {
        visible.push(g);
      }
    }
    this.groups = visible;
    this.nodeType.clear();
    this.nodeProvider.clear();
    for (const n of state.nodes) {
      this.nodeType.set(n.name, n.type);
      if (n.provider !== undefined && n.provider !== '') {
        this.nodeProvider.set(n.name, n.provider);
      }
    }
    let activeOk: boolean = false;
    for (const g of visible) {
      if (g.name === this.activeGroup) {
        activeOk = true;
      }
    }
    if (!activeOk) {
      this.activeGroup = visible.length > 0 ? visible[0].name : '';
    }
    if (!this.unfoldSeeded && visible.length > 0) {
      // Start with the first group open so the list view is not just headers.
      this.unfoldSeeded = true;
      this.unfoldSet.add(visible[0].name);
      this.unfoldNames = this.sortedUnfold();
    }
    if (this.unfoldNames.length > 0) {
      // Drop names that vanished from the group list.
      let pruned: boolean = false;
      const kept: string[] = [];
      for (const name of this.unfoldNames) {
        if (this.findGroup(name) !== null) {
          kept.push(name);
        } else {
          pruned = true;
        }
      }
      if (pruned) {
        this.unfoldSet.clear();
        for (const name of kept) {
          this.unfoldSet.add(name);
        }
        this.unfoldNames = kept;
      }
    }
  }

  private render(): void {
    this.revision++;
    if (this.host !== null) {
      this.host.requestRender();
    }
  }

  // ---- style prefs (FlClash ProxiesStyleProps) ----------------------------

  private loadStyle(): void {
    const store: SettingsStore = SettingsStore.get();
    const def: ProxiesStyleProps = defaultProxiesStyle();
    const s: ProxiesStyleProps = defaultProxiesStyle();
    s.type = store.getString(PREF_TYPE, def.type);
    s.sortType = store.getString(PREF_SORT, def.sortType);
    s.layout = store.getString(PREF_LAYOUT, def.layout);
    s.iconStyle = store.getString(PREF_ICON_STYLE, def.iconStyle);
    s.cardType = store.getString(PREF_CARD_TYPE, def.cardType);
    s.hideTimeoutProxies = store.getBoolean(PREF_HIDE_TIMEOUT, def.hideTimeoutProxies);
    this.style = normalizeProxiesStyle(s);
  }

  styleSnapshot(): ProxiesStyleProps {
    return cloneProxiesStyle(this.style);
  }

  setType(value: string): void {
    this.style.type = value;
    SettingsStore.get().setString(PREF_TYPE, value);
    this.style = normalizeProxiesStyle(this.style);
    this.render();
  }

  setSortType(value: string): void {
    this.style.sortType = value;
    SettingsStore.get().setString(PREF_SORT, value);
    this.style = normalizeProxiesStyle(this.style);
    this.render();
  }

  setLayout(value: string): void {
    this.style.layout = value;
    SettingsStore.get().setString(PREF_LAYOUT, value);
    this.style = normalizeProxiesStyle(this.style);
    this.render();
  }

  setIconStyle(value: string): void {
    this.style.iconStyle = value;
    SettingsStore.get().setString(PREF_ICON_STYLE, value);
    this.style = normalizeProxiesStyle(this.style);
    this.render();
  }

  setCardType(value: string): void {
    this.style.cardType = value;
    SettingsStore.get().setString(PREF_CARD_TYPE, value);
    this.style = normalizeProxiesStyle(this.style);
    this.render();
  }

  setHideTimeoutProxies(value: boolean): void {
    this.style.hideTimeoutProxies = value;
    SettingsStore.get().setBoolean(PREF_HIDE_TIMEOUT, value);
    this.render();
  }

  // ---- group / unfold / search --------------------------------------------

  setActiveGroup(name: string): void {
    if (this.activeGroup === name) {
      return;
    }
    this.activeGroup = name;
    this.render();
  }

  setSearchText(text: string): void {
    if (this.searchText === text) {
      return;
    }
    this.searchText = text;
    this.render();
  }

  findGroup(name: string): ProxyGroup | null {
    for (const g of this.groups) {
      if (g.name === name) {
        return g;
      }
    }
    return null;
  }

  groupInfo(name: string): GroupInfo | null {
    for (const g of this.proxyState.groups) {
      if (g.name === name) {
        return g;
      }
    }
    return null;
  }

  isGroupName(name: string): boolean {
    return this.groupSet.has(name);
  }

  isUnfolded(name: string): boolean {
    return this.unfoldSet.has(name);
  }

  toggleUnfold(name: string): void {
    if (this.unfoldSet.has(name)) {
      this.unfoldSet.delete(name);
    } else {
      this.unfoldSet.add(name);
    }
    this.unfoldNames = this.sortedUnfold();
    this.render();
  }

  private sortedUnfold(): string[] {
    const out: string[] = [];
    for (const g of this.groups) {
      if (this.unfoldSet.has(g.name)) {
        out.push(g.name);
      }
    }
    return out;
  }

  /** Members of a group after search filter, hide-timeout and sort. */
  displayNodes(group: ProxyGroup): ProxyNode[] {
    const out: ProxyNode[] = [];
    const q: string = this.searchText.trim().toLowerCase();
    for (const n of group.nodes) {
      if (q !== '' && n.name.toLowerCase().indexOf(q) < 0) {
        continue;
      }
      if (this.style.hideTimeoutProxies) {
        const d: number | undefined = this.delays.get(n.name);
        if (d !== undefined && d < 0) {
          continue;
        }
      }
      out.push(n);
    }
    if (this.style.sortType === 'name') {
      out.sort((a: ProxyNode, b: ProxyNode) => a.name.localeCompare(b.name));
    } else if (this.style.sortType === 'delay') {
      out.sort((a: ProxyNode, b: ProxyNode) => this.sortRank(a.name) - this.sortRank(b.name));
    }
    return out;
  }

  private sortRank(name: string): number {
    const d: number | undefined = this.delays.get(name);
    if (d === undefined) {
      return 100000000;
    }
    if (d < 0) {
      return 99999999;
    }
    return d;
  }

  // ---- delay state --------------------------------------------------------

  hasDelay(name: string): boolean {
    return this.delays.has(name);
  }

  delayOf(name: string): number {
    const d: number | undefined = this.delays.get(name);
    return d !== undefined ? d : 0;
  }

  isTesting(name: string): boolean {
    return this.testing.has(name);
  }

  isGroupTesting(name: string): boolean {
    return this.testingGroups.has(name);
  }

  /** Seeds delays from proxy.states (latest history record per proxy). */
  async refreshStates(names?: string[]): Promise<void> {
    try {
      const states: ProxyState[] = await ProxyApi.get().states(names);
      let changed: boolean = false;
      for (const s of states) {
        if (s.name === '') {
          continue;
        }
        const d: number | undefined = latestHistoryDelay(s.history);
        if (d !== undefined && this.delays.get(s.name) !== d) {
          this.delays.set(s.name, d);
          changed = true;
        }
      }
      if (changed) {
        this.render();
      }
    } catch (err) {
      // best effort: core may be mid-connect or proxy.states unsupported
    }
  }

  /**
   * Delay settings, aligned with WS2's actual keys (INT2):
   *  - timeout: local pref `settings.delayTestTimeout` (WS2 SettingsState /
   *    GeneralPage; default 8000 ms)
   *  - URL: per-profile override key `general.test-url` in WS2 OverrideState
   *    (Recipe patch `/test-url`; default gstatic 204 = DEFAULT_DELAY_URL)
   *  - expected status: WS2 has no pref for it → '' (the group's own
   *    expectedStatus wins in groupDelay()/singleDelay())
   * Also honours a `testUrl` / `delayTestTimeout` echoed in config.general raw.
   */
  delaySettings(): DelaySettings {
    let url: string = DEFAULT_DELAY_URL;
    let timeout: number = DEFAULT_DELAY_TIMEOUT;
    const expected: string = '';
    const store: SettingsStore = SettingsStore.get();
    const storedTimeout: number = store.getNumber('settings.delayTestTimeout', 0);
    let hasTimeout: boolean = false;
    if (storedTimeout > 0) {
      timeout = normalizeTimeoutMs(storedTimeout);
      hasTimeout = true;
    }
    let hasUrl: boolean = false;
    const pid: string = AppStore.get().selectedProfileId;
    if (pid !== '') {
      try {
        const rawUrl: Object | null = OverrideState.get().get(pid, 'general.test-url');
        if (rawUrl !== null && typeof rawUrl === 'string' && (rawUrl as string) !== '') {
          url = rawUrl as string;
          hasUrl = true;
        }
      } catch (err) {
        // keep the default URL
      }
    }
    const general = AppStore.get().general;
    if (general !== null && general.raw !== '') {
      try {
        const rec: Record<string, Object> = JSON.parse(general.raw) as Record<string, Object>;
        const ru: Object | undefined = rec['testUrl'];
        if (typeof ru === 'string' && !hasUrl) {
          const su: string = ru as string;
          if (su !== '') {
            url = su;
          }
        }
        const rt: Object | undefined = rec['delayTestTimeout'];
        if (typeof rt === 'number' && !hasTimeout) {
          timeout = normalizeTimeoutMs(rt as number);
        }
      } catch (err) {
        // raw is diagnostics only
      }
    }
    return { url: url, timeout: timeout, expected: expected };
  }

  // ---- selection (proxy.select) -------------------------------------------

  /**
   * Mirrors FlClash `selectGroupProxy` (views/proxies/card.dart):
   *  - Selector groups: pick the tapped member;
   *  - computed groups (URLTest / Fallback / Smart): tap pins the member as
   *    the preferred one, tapping the pinned member clears the pin (`proxy: ''`);
   *  - any other group kind: not selectable (notSelectedTip banner).
   */
  async select(groupName: string, proxyName: string): Promise<void> {
    this.lastMessage = '';
    if (!this.connected) {
      this.render();
      return;
    }
    const g: ProxyGroup | null = this.findGroup(groupName);
    const t: string = g !== null ? g.type.toLowerCase() : '';
    const isSelector: boolean = t === 'selector' || t === 'select';
    const isComputed: boolean = t === 'urltest' || t === 'url-test' || t === 'fallback' || t === 'smart';
    if (!isSelector && !isComputed) {
      this.lastMessage = Strings.t(K.notSelectedTip);
      this.render();
      return;
    }
    let target: string = proxyName;
    if (isComputed) {
      const now: string = g !== null && g.now !== undefined ? g.now : '';
      target = now === proxyName ? '' : proxyName;
    }
    try {
      await ProxyApi.get().select(groupName, target);
    } catch (err) {
      this.lastMessage = rpcErrorMessage(err, 'proxy.select failed');
    }
    this.render();
  }

  /** Clears a computed group's pick (proxy.select {group, proxy: ''}). */
  async clearSelection(groupName: string): Promise<void> {
    this.lastMessage = '';
    if (!this.connected) {
      return;
    }
    try {
      await ProxyApi.get().select(groupName, '');
    } catch (err) {
      this.lastMessage = rpcErrorMessage(err, 'proxy.select failed');
    }
    this.render();
  }

  // ---- delay.test (single node) -------------------------------------------

  async testNode(name: string, groupName: string = ''): Promise<void> {
    if (this.testing.has(name)) {
      return;
    }
    if (!this.connected) {
      return;
    }
    const s: DelaySettings = this.delaySettings();
    const info: GroupInfo | null = this.groupInfo(groupName);
    const url: string = info !== null && info.testUrl !== '' ? info.testUrl : s.url;
    const expected: string =
      info !== null && info.expectedStatus !== undefined && info.expectedStatus !== '' ? info.expectedStatus : s.expected;
    this.lastMessage = '';
    this.testing.add(name);
    this.render();
    try {
      const result: DelayResult | null = await ProxyApi.get().delayTest(name, url, s.timeout, expected);
      this.delays.set(name, result !== null ? result.value : -2);
    } catch (err) {
      this.delays.set(name, -2);
      this.lastMessage = rpcErrorMessage(err, 'delay.test failed');
    }
    this.testing.delete(name);
    this.render();
  }

  // ---- delay.run (batch stream) -------------------------------------------

  /** Tests every leaf node of one group. */
  async testGroup(groupName: string): Promise<void> {
    const g: ProxyGroup | null = this.findGroup(groupName);
    if (g === null) {
      return;
    }
    const info: GroupInfo | null = this.groupInfo(groupName);
    const s: DelaySettings = this.delaySettings();
    const url: string = info !== null && info.testUrl !== '' ? info.testUrl : s.url;
    const expected: string =
      info !== null && info.expectedStatus !== undefined && info.expectedStatus !== '' ? info.expectedStatus : s.expected;
    const names: string[] = this.leafNames(this.displayNodes(g));
    if (names.length === 0) {
      return;
    }
    await this.startBatch(names, url, s.timeout, expected, 'group', groupName);
  }

  /** Tests every leaf node of every visible group (the page's test-all). */
  async testAll(): Promise<void> {
    const s: DelaySettings = this.delaySettings();
    const seen: Set<string> = new Set<string>();
    const names: string[] = [];
    for (const g of this.groups) {
      for (const n of this.leafNames(this.displayNodes(g))) {
        if (!seen.has(n)) {
          seen.add(n);
          names.push(n);
        }
      }
    }
    if (names.length === 0) {
      return;
    }
    await this.startBatch(names, s.url, s.timeout, s.expected, 'all', '');
  }

  private leafNames(nodes: ProxyNode[]): string[] {
    const out: string[] = [];
    for (const n of nodes) {
      if (this.nodeType.has(n.name) && !this.groupSet.has(n.name)) {
        out.push(n.name);
      }
    }
    return out;
  }

  private async startBatch(names: string[], url: string, timeout: number, expected: string,
    label: string, groupName: string): Promise<void> {
    this.testing.clear();
    this.testingGroups.clear();
    for (const n of names) {
      this.testing.add(n);
    }
    if (label === 'group' && groupName !== '') {
      this.testingGroups.add(groupName);
    }
    this.delayRunning = true;
    this.delayRunLabel = label;
    this.lastMessage = '';
    this.render();
    try {
      const ok: boolean = await ProxyApi.get().startDelayRun(names, url, timeout, expected);
      if (!ok) {
        this.testing.clear();
        this.testingGroups.clear();
        this.delayRunning = false;
        this.delayRunLabel = '';
        this.lastMessage = 'delay.run unavailable';
        this.render();
      }
    } catch (err) {
      this.testing.clear();
      this.testingGroups.clear();
      this.delayRunning = false;
      this.delayRunLabel = '';
      this.lastMessage = rpcErrorMessage(err, 'delay.run failed');
      this.render();
    }
  }

  private onDelayRunEvent(event: DelayRunEvent): void {
    if (!this.delayRunning) {
      return;
    }
    if (event.type === 'result') {
      this.delays.set(event.name, event.value);
      this.testing.delete(event.name);
      this.render();
      return;
    }
    if (event.type === 'done') {
      for (const n of this.toArray(this.testing)) {
        // A node the core skipped (removed mid-run): mark as failed, stop spinner.
        this.delays.set(n, -2);
      }
      this.testing.clear();
      this.testingGroups.clear();
      this.delayRunning = false;
      this.delayRunLabel = '';
      ProxyApi.get().stopDelayRun();
      this.render();
    }
  }

  private toArray(set: Set<string>): string[] {
    const out: string[] = [];
    set.forEach((v: string) => {
      out.push(v);
    });
    return out;
  }

  // ---- providers ----------------------------------------------------------

  /** Nodes that belong to a proxy provider (NodeInfo.provider === name). */
  nodesOfProvider(providerName: string): NodeInfo[] {
    const out: NodeInfo[] = [];
    for (const n of this.proxyState.nodes) {
      if (n.provider !== undefined && n.provider === providerName) {
        out.push(n);
      }
    }
    return out;
  }
}
