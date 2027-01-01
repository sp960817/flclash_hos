/**
 * MeshState — WS8 state feature for the Tailscale / mesh pages
 * (`AppStore.registerFeature`, key 'mesh', docs/ARCHITECTURE.md §6.2).
 *
 * Holds:
 *  - Tailscale settings (device-local, persisted in SettingsStore `tailscale.*`)
 *  - the live MeshStatus from `mesh.watch` (ConcordCore.onMesh sink) / `mesh.status`
 *  - login / logout / exit-node / ping action state and the last RPC error
 *
 * The core session may be a local core or the VPN extension's core; on every
 * transition (`onCoreConnected` / `onCoreDisconnected`) the watch is re-opened
 * and status re-read; while disconnected the page renders an explicit
 * "core disconnected" state instead of stale data.
 */
import { AppStore } from '../AppStore';
import { ProfileItem } from '../Models';
import { Strings, K } from '../Strings';
import { ConcordCore } from '../ConcordCore';
import { FeatureHost, FeatureState } from './FeatureState';
import { MeshStatus } from '../models/CoreModels';
import { MeshApi } from '../MeshApi';
import {
  MeshPeerInfo,
  MeshPingResult,
  TailscaleSettings,
  meshPeerName,
  parseOwnPeer,
  parsePeerList
} from '../models/MeshModels';

const LOGIN_LINK_TIMEOUT_MS: number = 35000;

export class MeshState extends FeatureState {
  readonly key: string = 'mesh';

  private offMesh: (() => void) | null = null;
  private host: FeatureHost | null = null;
  private loginPoll: number = -1;
  private loginTimer: number = -1;

  private foreground: boolean = true;
  private ownCache: MeshPeerInfo | null = null;
  private peersCache: MeshPeerInfo[] | null = null;
  private generation: number = 0;
  private opening: Promise<boolean> | null = null;
  private readId: number = 0;
  private eventId: number = 0;
  private editId: number = 0;
  private applyQueue: Promise<boolean> = Promise.resolve(true);
  private applyFailure: string = '';
  private failureProfile: string = '';

  get applyError(): string {
    return this.failureProfile === AppStore.get().selectedProfileId ? this.applyFailure : '';
  }

  /** Persisted Tailscale form values. */
  settings: TailscaleSettings = new TailscaleSettings();
  /** Latest mesh.watch snapshot/event or mesh.status reply. */
  status: MeshStatus | null = null;
  /** Whether the main core session is connected. */
  coreConnected: boolean = false;
  /** Last mesh.watch / mesh.status read error ('' when ok). */
  watchError: string = '';
  /** Last action error (login/logout/exit node). */
  lastError: string = '';
  /** mesh.login was sent and the login link has not arrived yet. */
  loginPending: boolean = false;
  /** A mesh.setExitNode call is in flight; label shown as "Switching to …". */
  exitPendingLabel: string = '';
  exiting: boolean = false;
  /** Active recipe config.apply is in flight. */
  inboundBusy: boolean = false;
  /** Peer address whose mesh.ping is in flight. */
  pingBusyAddr: string = '';
  /** Ping results / errors keyed by peer address. */
  pingResults: Map<string, MeshPingResult> = new Map<string, MeshPingResult>();
  pingErrors: Map<string, string> = new Map<string, string>();
  /** Bumped on every reply so a re-render reads plain fields. */
  revision: number = 0;

  /** Registers (once) and returns the shared MeshState registered in AppStore. */
  static ensure(): MeshState {
    const store: AppStore = AppStore.get();
    const existing: FeatureState | null = store.getFeature('mesh');
    if (existing instanceof MeshState) {
      return existing as MeshState;
    }
    const fresh: MeshState = new MeshState();
    store.registerFeature(fresh);
    return fresh;
  }

  /** The registered MeshState (or a fresh unregistered one for previews). */
  static current(): MeshState {
    return MeshState.ensure();
  }

  attach(host: FeatureHost): void {
    this.host = host;
    this.settings = TailscaleSettings.load();
    this.offMesh = host.core.onMesh((status: MeshStatus) => {
      if (this.isLive() && (status.network === MeshApi.NETWORK || status.network === '')) {
        this.eventId++;
        this.onStatus(status);
      }
    });
  }

  onCoreConnected(): void {
    this.settings = TailscaleSettings.load();
    this.coreConnected = true;
    this.applyFailure = '';
    this.watchError = '';
    this.lastError = '';
    this.refresh();
  }

  onCoreDisconnected(): void {
    this.coreConnected = false;
    this.editId++;
    this.inboundBusy = false;
    this.resetNetwork();
    this.render();
  }

  private resetNetwork(): void {
    this.generation++;
    this.readId++;
    this.opening = null;
    this.status = null;
    this.ownCache = null;
    this.peersCache = null;
    AppStore.get().meshStatus = null;
    this.watchError = '';
    this.loginPending = false;
    this.clearLoginTimer();
    this.exiting = false;
    this.exitPendingLabel = '';
    this.pingBusyAddr = '';
    this.pingResults.clear();
    this.pingErrors.clear();
    ConcordCore.get().unwatch('mesh');
  }

  dispose(): void {
    this.offMesh?.();
    this.offMesh = null;
    this.host = null;
    this.onCoreDisconnected();
  }

  // ---- derived views ------------------------------------------------------

  ownPeer(): MeshPeerInfo | null {
    return this.ownCache;
  }

  peers(): MeshPeerInfo[] {
    if (this.peersCache === null) {
      this.peersCache = this.status !== null ? parsePeerList(this.status.peers) : [];
    }
    return this.peersCache.slice();
  }

  displayName(peer: MeshPeerInfo): string {
    return meshPeerName(this.ownPeer(), peer);
  }

  /** Whether the mesh watch should be live (enabled + connected). */
  isLive(): boolean {
    return this.coreConnected && this.settings.enable;
  }

  pingResult(addr: string): MeshPingResult | null {
    const r: MeshPingResult | undefined = this.pingResults.get(addr);
    return r !== undefined ? r : null;
  }

  pingError(addr: string): string {
    const e: string | undefined = this.pingErrors.get(addr);
    return e !== undefined ? e : '';
  }

  // ---- watch / refresh ----------------------------------------------------

  private onStatus(status: MeshStatus): void {
    const fetching = this.status !== null && this.status.login.state === 'fetching';
    this.status = status;
    this.ownCache = parseOwnPeer(status.own);
    this.peersCache = null;
    AppStore.get().meshStatus = status;
    if (status.state !== 'needsLogin' || status.login.state === 'ready' || status.login.state === 'failed') {
      this.loginPending = false;
      this.clearLoginTimer();
    }
    if (!fetching && status.state === 'needsLogin' && status.login.state === 'fetching' && !this.loginPending) {
      this.loginPending = true;
      this.armLoginTimer();
    }
    this.watchError = '';
    this.render();
  }

  private async openWatch(core: ConcordCore): Promise<boolean> {
    if (this.opening === null) {
      this.opening = core.watchMesh(MeshApi.NETWORK);
    }
    const pending = this.opening;
    try {
      return await pending;
    } finally {
      if (this.opening === pending) {
        this.opening = null;
      }
    }
  }

  async refresh(): Promise<void> {
    const core: ConcordCore = ConcordCore.get();
    if (!this.isLive() || !core.isConnected() || this.host === null || this.inboundBusy) {
      this.render();
      return;
    }
    const read = ++this.readId;
    const event = this.eventId;
    let watching = false;
    try {
      watching = await this.openWatch(core);
    } catch (err) {
      // A one-shot read can still supply useful status.
    }
    if (read !== this.readId) {
      return;
    }
    if (this.eventId === event) {
      try {
        const st = await MeshApi.status();
        if (read !== this.readId || event !== this.eventId) {
          return;
        }
        if (st !== null && st.state !== '' && (st.network === MeshApi.NETWORK || st.network === '')) {
          this.onStatus(st);
        } else {
          this.watchError = Strings.t(K.tailnetWatchFailed);
        }
      } catch (err) {
        if (read !== this.readId || event !== this.eventId) {
          return;
        }
        this.watchError = Strings.t(K.tailnetWatchFailed);
      }
    }
    if (!watching) {
      this.watchError = Strings.t(K.tailnetWatchFailed);
    }
    this.render();
  }

  // ---- settings -----------------------------------------------------------

  async setSettings(next: TailscaleSettings): Promise<boolean> {
    const prev = this.settings;
    const identity = prev.enable !== next.enable || prev.hostname !== next.hostname ||
      prev.authKey !== next.authKey || prev.controlUrl !== next.controlUrl || prev.ephemeral !== next.ephemeral;
    const routing = prev.acceptRoutes !== next.acceptRoutes || prev.exitNode !== next.exitNode ||
      prev.exitNodeAllowLanAccess !== next.exitNodeAllowLanAccess;
    const ports = !prev.sameInbound(next);
    if (!identity && !routing && !ports) {
      if (this.applyError !== '') {
        return this.applySettings();
      }
      if (this.inboundBusy) {
        return this.applyQueue;
      }
      return true;
    }
    // IntegrationHooks reads the device patch synchronously from SettingsStore.
    this.settings = next.copy();
    this.settings.save();
    this.lastError = '';
    if (identity) {
      this.resetNetwork();
    }
    if (!this.coreConnected || (!next.enable && !prev.enable && !ports && !this.inboundBusy)) {
      this.render();
      return true;
    }
    return this.applySettings();
  }

  async setDialer(profileId: string, name: string): Promise<boolean> {
    const store = AppStore.get();
    if (profileId === '' || store.selectedProfileId !== profileId ||
      !store.profiles.some((p: ProfileItem) => p.id === profileId)) {
      return false;
    }
    TailscaleSettings.saveDialer(profileId, name);
    this.lastError = '';
    if (!this.isLive()) {
      this.render();
      return true;
    }
    return this.applySettings();
  }

  /** Serialize config.apply and skip superseded edits waiting in the queue. */
  applySettings(): Promise<boolean> {
    if (!this.coreConnected) {
      return Promise.resolve(false);
    }
    const edit = ++this.editId;
    this.readId++;
    this.inboundBusy = true;
    this.applyFailure = '';
    const profileId = AppStore.get().selectedProfileId;
    this.applyQueue = this.applyQueue.then(() => this.applyLatest(edit, profileId));
    this.render();
    return this.applyQueue;
  }

  private async applyLatest(edit: number, profileId: string): Promise<boolean> {
    if (edit !== this.editId) {
      return false;
    }
    if (AppStore.get().selectedProfileId !== profileId) {
      this.inboundBusy = false;
      this.render();
      this.refresh();
      return false;
    }
    let failure = '';
    try {
      const ok = await MeshApi.applyTailscaleInbound(this.settings.inboundTcp, this.settings.inboundUdp);
      if (!ok) {
        failure = Strings.t(K.tailnetProxyNoProfile);
      }
    } catch (err) {
      // A compose error may echo the full patch, including credentials.
      failure = Strings.t(K.failedItem, [Strings.t(K.applyNow), Strings.t(K.tailnetFailed)]);
    }
    if (edit !== this.editId) {
      return false;
    }
    this.inboundBusy = false;
    this.failureProfile = profileId;
    this.applyFailure = AppStore.get().selectedProfileId === profileId ? failure : '';
    this.render();
    this.refresh();
    return failure === '';
  }

  // ---- actions ------------------------------------------------------------

  /** mesh.login {network} — the link arrives in status.login {state:"ready", url}. */
  async signIn(): Promise<void> {
    if (!this.isLive() || this.inboundBusy || this.loginPending) {
      return;
    }
    const st: MeshStatus | null = this.status;
    if (st === null || st.state !== 'needsLogin') {
      return;
    }
    this.readId++;
    this.loginPending = true;
    this.lastError = '';
    this.armLoginTimer();
    this.render();
    const generation = this.generation;
    try {
      await MeshApi.login(this.settings.authKey.trim() !== '');
    } catch (err) {
      if (generation !== this.generation || !this.loginPending) {
        return;
      }
      this.lastError = Strings.t(K.failedItem, [Strings.t(K.signIn), Strings.t(K.tailnetFailed)]);
      this.loginPending = false;
      this.clearLoginTimer();
    }
    this.render();
  }

  /** mesh.logout {network}. */
  async signOut(): Promise<void> {
    if (!this.isLive() || this.inboundBusy) {
      return;
    }
    this.lastError = '';
    this.render();
    const generation = this.generation;
    try {
      await MeshApi.logout();
      if (generation !== this.generation) {
        return;
      }
      await this.refresh();
    } catch (err) {
      if (generation !== this.generation) {
        return;
      }
      this.lastError = Strings.t(K.failedItem, [Strings.t(K.signOut), Strings.t(K.tailnetFailed)]);
      this.render();
    }
  }

  /**
   * mesh.setExitNode {network, exitNode}: `addr` is the peer's first address,
   * '' for no exit node. Remembers the choice in settings.exitNode on success.
   */
  async selectExitNode(addr: string, label: string): Promise<void> {
    if (!this.isLive() || this.inboundBusy || this.exiting) {
      return;
    }
    this.exiting = true;
    this.exitPendingLabel = addr === '' ? '' : label;
    this.lastError = '';
    this.render();
    const generation = this.generation;
    try {
      const previous = this.settings.exitNode;
      this.settings.exitNode = addr;
      this.settings.save();
      if (!await this.applySettings()) {
        this.settings.exitNode = previous;
        this.settings.save();
        throw new Error(this.applyError);
      }
      if (generation !== this.generation) {
        return;
      }
      await this.refresh();
      if (generation !== this.generation) {
        return;
      }
    } catch (err) {
      if (generation !== this.generation) {
        return;
      }
      this.lastError = Strings.t(K.failedItem, [Strings.t(K.exitNode), Strings.t(K.tailnetFailed)]);
    }
    this.exiting = false;
    this.exitPendingLabel = '';
    this.render();
  }

  /** mesh.ping {network, addr, timeoutMs} for one peer address. */
  async pingPeer(addr: string): Promise<void> {
    if (!this.isLive() || addr === '' || this.pingBusyAddr !== '') {
      return;
    }
    this.pingBusyAddr = addr;
    this.pingErrors.delete(addr);
    this.render();
    const generation = this.generation;
    try {
      const result: MeshPingResult | null = await MeshApi.ping(addr, 5000);
      if (generation !== this.generation) {
        return;
      }
      if (result !== null) {
        this.pingResults.set(addr, result);
      }
    } catch (err) {
      if (generation !== this.generation) {
        return;
      }
      this.pingErrors.set(addr, Strings.t(K.failedItem, [Strings.t(K.ping), Strings.t(K.tailnetFailed)]));
    }
    this.pingBusyAddr = '';
    this.render();
  }

  dismissError(): void {
    this.lastError = '';
    this.render();
  }

  // Some cores send fetching, but no terminal login event. Read until ready,
  // failed or the bounded link timeout, with at most one fallback read in flight.
  private scheduleLoginPoll(): void {
    if (!this.foreground) {
      return;
    }
    this.loginPoll = setTimeout(async () => {
      const poll = this.loginPoll;
      await this.refresh();
      if (poll === this.loginPoll && this.loginPending && this.isLive()) {
        this.scheduleLoginPoll();
      }
    }, 2000);
  }

  private armLoginTimer(): void {
    this.clearLoginTimer();
    this.scheduleLoginPoll();
    this.loginTimer = setTimeout(() => {
      this.loginTimer = -1;
      if (this.loginPending) {
        this.loginPending = false;
        this.clearLoginTimer();
        this.lastError = Strings.t(K.timeout);
        this.render();
      }
    }, LOGIN_LINK_TIMEOUT_MS);
  }

  onForegroundChanged(active: boolean): void {
    this.foreground = active;
    if (!active && this.loginPoll >= 0) {
      clearTimeout(this.loginPoll);
      this.loginPoll = -1;
    } else if (active && this.loginPending && this.isLive() && this.loginPoll < 0) {
      this.scheduleLoginPoll();
    }
  }

  private clearLoginTimer(): void {
    if (this.loginPoll >= 0) {
      clearTimeout(this.loginPoll);
      this.loginPoll = -1;
    }
    if (this.loginTimer >= 0) {
      clearTimeout(this.loginTimer);
      this.loginTimer = -1;
    }
  }

  private render(): void {
    this.revision++;
    if (this.host !== null) {
      this.host.requestRender('mesh');
    }
  }
}
