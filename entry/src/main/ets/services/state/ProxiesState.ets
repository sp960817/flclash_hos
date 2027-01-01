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
 *   - per-node delay results (Map probe key → ms, -1 timeout, -2 failure) seeded
 *     from proxy.states history on connect and updated by delay.test /
 *     bounded batches of the same RPC;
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

interface Probe {
  name: string;
  url: string;
  expected: string;
  key: string;
}

// SettingsStore keys (flat dotted, same style as theme.* / locale).
const PREF_TYPE: string = 'proxies.type';
const PREF_SORT: string = 'proxies.sortType';
const PREF_LAYOUT: string = 'proxies.layout';
const PREF_ICON_STYLE: string = 'proxies.iconStyle';
const PREF_CARD_TYPE: string = 'proxies.cardType';
const PREF_HIDE_TIMEOUT: string = 'proxies.hideTimeoutProxies';
/** Coalesce per-node delay.result revisions during a batch test. */
const DELAY_RENDER_INTERVAL_MS: number = 100;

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
  private offProxies: (() => void) | null = null;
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

  private session: number = 0;
  private profileId: string = '';
  private probesByGroup: Map<string, GroupInfo> = new Map<string, GroupInfo>();
  private defaultUrl: string = DEFAULT_DELAY_URL;
  delayRunning: boolean = false;
  /** Display label of the running batch: 'all' or 'group'. */
  delayRunLabel: string = '';
  /** Last RPC error text ('' when none). */
  lastMessage: string = '';

  private nodeType: Map<string, string> = new Map<string, string>();
  unavailable: Map<string, string> = new Map<string, string>();
  private nodeProvider: Map<string, string> = new Map<string, string>();
  /** Probe keys depend on group topology + defaultUrl, not delay results. */
  private probeCache: Map<string, Probe> = new Map<string, Probe>();
  private delays: Map<string, number> = new Map<string, number>();
  private testing: Set<string> = new Set<string>();
  private testingGroups: Set<string> = new Set<string>();
  private unfoldSet: Set<string> = new Set<string>();
  private unfoldSeeded: boolean = false;
  private delayRenderTimer: number = -1;

  // ---- FeatureState -------------------------------------------------------

  attach(host: FeatureHost): void {
    this.host = host;
    this.loadStyle();
    this.applyState(host.core.getProxyState());
    this.connected = host.core.isConnected();
    this.offProxies = host.core.onProxies((state: ProxyGroups) => {
      this.applyState(state);
      this.render();
    });
  }

  onCoreConnected(): void {
    this.connected = true;
    this.updateDefaultUrl(this.delaySettings().url);
    if (this.host !== null) {
      this.applyState(this.host.core.getProxyState());
    }
    this.render();
    this.refreshStates(undefined, true).catch(() => {
      // proxy.states is best-effort seeding; local tests still update delays
    });
  }

  onCoreDisconnected(): void {
    this.connected = false;
    this.resetProbes();
    this.lastMessage = '';
    this.render();
  }

  private resetProbes(): void {
    this.cancelDelayRender();
    this.testing.clear();
    this.testingGroups.clear();
    this.delayRunning = false;
    this.delayRunLabel = '';
    this.session++;
    this.delays.clear();
    this.probeCache.clear();
  }

  private updateDefaultUrl(url: string): void {
    if (this.defaultUrl !== url) {
      this.defaultUrl = url;
      this.probeCache.clear();
    }
  }

  dispose(): void {
    this.offProxies?.();
    this.offProxies = null;
    this.host = null;
    this.connected = false;
    this.resetProbes();
  }

  // ---- state reduction ----------------------------------------------------

  // A watch can replace nodes without reconnecting. Group selection changes
  // and additions alone preserve existing results, including early history.
  private nodesReplaced(nodes: NodeInfo[]): boolean {
    let retained = 0;
    for (const node of nodes) {
      if (!this.nodeType.has(node.name)) {
        continue;
      }
      if (this.nodeType.get(node.name) !== node.type ||
        (this.nodeProvider.get(node.name) ?? '') !== (node.provider ?? '')) {
        return true;
      }
      retained++;
    }
    return retained !== this.nodeType.size;
  }

  private applyState(state: ProxyGroups): void {
    const profile = AppStore.get().selectedProfileId;
    if (profile !== this.profileId || this.nodesReplaced(state.nodes)) {
      this.resetProbes();
      this.defaultUrl = this.delaySettings().url;
      this.profileId = profile;
    }
    // Groups' now/testUrl/fixed and the node map below can change in place.
    this.probeCache.clear();
    this.proxyState = state;
    const ui: ProxyGroup[] = proxyGroupsToUi(state);
    this.probesByGroup.clear();
    for (const g of state.groups) {
      this.probesByGroup.set(g.name, g);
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
    this.unavailable.clear();
    for (const n of state.nodes) {
      this.nodeType.set(n.name, n.type);
      if (n.unavailable) {
        this.unavailable.set(n.name, n.unavailable);
      }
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
      this.host.requestRender('proxies');
    }
  }

  private cancelDelayRender(): void {
    if (this.delayRenderTimer !== -1) {
      clearTimeout(this.delayRenderTimer);
      this.delayRenderTimer = -1;
    }
  }

  private scheduleDelayRender(): void {
    if (this.delayRenderTimer !== -1) {
      return;
    }
    this.delayRenderTimer = setTimeout(() => {
      this.delayRenderTimer = -1;
      this.render();
    }, DELAY_RENDER_INTERVAL_MS);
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
    if (this.style.type === value) {
      return;
    }
    this.style.type = value;
    SettingsStore.get().setString(PREF_TYPE, value);
    this.style = normalizeProxiesStyle(this.style);
    this.render();
  }

  setSortType(value: string): void {
    if (this.style.sortType === value) {
      return;
    }
    this.style.sortType = value;
    SettingsStore.get().setString(PREF_SORT, value);
    this.style = normalizeProxiesStyle(this.style);
    this.render();
  }

  setLayout(value: string): void {
    if (this.style.layout === value) {
      return;
    }
    this.style.layout = value;
    SettingsStore.get().setString(PREF_LAYOUT, value);
    this.style = normalizeProxiesStyle(this.style);
    this.render();
  }

  setIconStyle(value: string): void {
    if (this.style.iconStyle === value) {
      return;
    }
    this.style.iconStyle = value;
    SettingsStore.get().setString(PREF_ICON_STYLE, value);
    this.style = normalizeProxiesStyle(this.style);
    this.render();
  }

  setCardType(value: string): void {
    if (this.style.cardType === value) {
      return;
    }
    this.style.cardType = value;
    SettingsStore.get().setString(PREF_CARD_TYPE, value);
    this.style = normalizeProxiesStyle(this.style);
    this.render();
  }

  setHideTimeoutProxies(value: boolean): void {
    if (this.style.hideTimeoutProxies === value) {
      return;
    }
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
    return this.probesByGroup.get(name) ?? null;
  }

  isGroupName(name: string): boolean {
    return this.probesByGroup.has(name);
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
  displayNodes(group: ProxyGroup, forTest: boolean = false): ProxyNode[] {
    const out: ProxyNode[] = [];
    const q: string = this.searchText.trim().toLowerCase();
    for (const n of group.nodes) {
      if (q !== '' && n.name.toLowerCase().indexOf(q) < 0) {
        continue;
      }
      if (forTest && this.unavailable.has(n.name)) {
        continue;
      }
      if (!forTest && !this.unavailable.has(n.name) && this.style.hideTimeoutProxies) {
        const d: number | undefined = this.delays.get(this.probe(n.name, group.name).key);
        if (d !== undefined && d < 0) {
          continue;
        }
      }
      out.push(n);
    }
    if (forTest) {
      return out;
    }
    if (this.style.sortType === 'name') {
      out.sort((a: ProxyNode, b: ProxyNode) => a.name.localeCompare(b.name));
    } else if (this.style.sortType === 'delay') {
      out.sort((a: ProxyNode, b: ProxyNode) => this.sortRank(a.name, group.name) - this.sortRank(b.name, group.name));
    }
    return out;
  }

  private sortRank(name: string, group: string): number {
    const d: number | undefined = this.delays.get(this.probe(name, group).key);
    if (d === undefined) {
      return 100000000;
    }
    if (d < 0) {
      return 99999999;
    }
    return d;
  }

  // ---- delay state --------------------------------------------------------

  /** Probe key for a node in its group; one traversal shared by card views. */
  probeKey(name: string, group: string = ''): string {
    return this.probe(name, group).key;
  }

  hasDelayForKey(key: string): boolean {
    return this.delays.has(key);
  }

  delayForKey(key: string): number {
    const d: number | undefined = this.delays.get(key);
    return d !== undefined ? d : 0;
  }

  isTestingKey(key: string): boolean {
    return this.testing.has(key);
  }

  hasDelay(name: string, group: string = ''): boolean {
    return this.delays.has(this.probeKey(name, group));
  }

  delayOf(name: string, group: string = ''): number {
    return this.delayForKey(this.probeKey(name, group));
  }

  isTesting(name: string, group: string = ''): boolean {
    return this.testing.has(this.probeKey(name, group));
  }

  isGroupTesting(name: string): boolean {
    return this.testingGroups.has(name);
  }

  /** Seeds delays from proxy.states (latest history record per proxy). */
  async refreshStates(names?: string[], seedOnly: boolean = false): Promise<void> {
    try {
      const session = this.session;
      const states: ProxyState[] = await ProxyApi.get().states(names);
      if (session !== this.session) {
        return;
      }
      let changed: boolean = false;
      for (const s of states) {
        if (s.name === '') {
          continue;
        }
        const d: number | undefined = latestHistoryDelay(s.history);
        // proxy.states can beat the initial proxy.watch snapshot. History
        // has no URL, so seed only the default probe and never alias groups.
        if (this.isGroupName(s.name)) {
          continue;
        }
        const key = this.defaultUrl + '\u0000\u0000' + s.name;
        if (seedOnly && this.delays.has(key)) {
          continue;
        }
        if (d !== undefined && !this.testing.has(key) && this.delays.get(key) !== d) {
          this.delays.set(key, d);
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
      // now is the live route, fixed is the user's pin. They can differ.
      target = g !== null && g.fixed === proxyName ? '' : proxyName;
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

  // Both cards and tests follow nested groups to the active outbound.
  private probe(name: string, group: string): Probe {
    const cacheKey: string = group + '\u0000' + name;
    const cached: Probe | undefined = this.probeCache.get(cacheKey);
    if (cached !== undefined) {
      return cached;
    }
    let info = this.groupInfo(group);
    let url = info !== null && info.testUrl !== '' ? info.testUrl : this.defaultUrl;
    let expected = info?.expectedStatus ?? '';
    let leaf = name;
    // Bound traversal even for cyclic or incomplete watch snapshots.
    for (let i = 0; i < this.probesByGroup.size; i++) {
      info = this.groupInfo(leaf);
      if (info === null) {
        break;
      }
      if (info.testUrl !== '') {
        url = info.testUrl;
        expected = info.expectedStatus ?? '';
      }
      leaf = info.now ?? '';
    }
    if (!this.nodeType.has(leaf) || this.isGroupName(leaf)) {
      leaf = '';
    }
    const out: Probe = { name: leaf, url: url, expected: expected, key: url + '\u0000' + expected + '\u0000' + leaf };
    this.probeCache.set(cacheKey, out);
    return out;
  }

  async testNode(name: string, groupName: string = ''): Promise<void> {
    if (!this.connected) {
      return;
    }
    const settings = this.delaySettings();
    this.updateDefaultUrl(settings.url);
    const target = this.probe(name, groupName);
    if (target.name === '' || this.testing.has(target.key)) {
      return;
    }
    this.lastMessage = '';
    this.testing.add(target.key);
    this.render();
    await this.runProbe(target, settings.timeout, this.session);
  }

  private async runProbe(target: Probe, timeout: number, session: number): Promise<void> {
    let value = -2;
    try {
      const result: DelayResult | null = await ProxyApi.get().delayTest(target.name, target.url, timeout, target.expected);
      if (result !== null) {
        value = result.value;
      }
    } catch (err) {
      if (session === this.session) {
        this.lastMessage = rpcErrorMessage(err, 'delay.test failed');
      }
    }
    if (session === this.session) {
      this.delays.set(target.key, value);
      this.testing.delete(target.key);
      if (this.delayRunning) {
        this.scheduleDelayRender();
      } else {
        this.render();
      }
    }
  }

  async testGroup(groupName: string): Promise<void> {
    const group = this.findGroup(groupName);
    if (group !== null) {
      await this.startBatch([group], 'group');
    }
  }

  async testAll(): Promise<void> {
    await this.startBatch(this.groups, 'all');
  }

  // v0.9.7 uses delay.test per target. A single delay.run watch cannot
  // represent mixed URLs and replacing it drops results from earlier tests.
  private async startBatch(groups: ProxyGroup[], label: string): Promise<void> {
    if (!this.connected || this.delayRunning) {
      return;
    }
    const settings = this.delaySettings();
    this.updateDefaultUrl(settings.url);
    const pending: Probe[] = [];
    for (const group of groups) {
      for (const node of this.displayNodes(group, true)) {
        const target = this.probe(node.name, group.name);
        if (target.name !== '' && !this.testing.has(target.key)) {
          pending.push(target);
          this.testing.add(target.key);
          this.testingGroups.add(group.name);
        }
      }
    }
    if (pending.length === 0) {
      return;
    }
    const session = this.session;
    this.delayRunning = true;
    this.delayRunLabel = label;
    this.lastMessage = '';
    this.render();
    const workers: Promise<void>[] = [];
    const count = Math.min(8, pending.length);
    pending.reverse();
    for (let i = 0; i < count; i++) {
      workers.push(this.runQueue(pending, settings.timeout, session));
    }
    await Promise.all(workers);
    if (session === this.session) {
      this.cancelDelayRender();
      this.testingGroups.clear();
      this.delayRunning = false;
      this.delayRunLabel = '';
      this.render();
    }
  }

  private async runQueue(pending: Probe[], timeout: number, session: number): Promise<void> {
    while (this.session === session) {
      const target = pending.pop();
      if (target === undefined) {
        return;
      }
      await this.runProbe(target, timeout, session);
    }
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
