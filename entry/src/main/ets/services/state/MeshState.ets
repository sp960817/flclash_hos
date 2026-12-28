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

  private host: FeatureHost | null = null;
  private loginTimer: number = -1;

  /** Persisted Tailscale form values. */
  settings: TailscaleSettings = new TailscaleSettings();
  /** Latest mesh.watch snapshot/event or mesh.status reply. */
  status: MeshStatus | null = null;
  /** Whether the main core session is connected. */
  coreConnected: boolean = false;
  /** Last mesh.watch / mesh.status read error ('' when ok). */
  watchError: string = '';
  /** Last action error (login/logout/exit node/inbound apply/refresh). */
  lastError: string = '';
  /** mesh.login was sent and the login link has not arrived yet. */
  loginPending: boolean = false;
  /** A mesh.setExitNode call is in flight; label shown as "Switching to …". */
  exitPendingLabel: string = '';
  exiting: boolean = false;
  /** tailscaleInbound config.apply is in flight. */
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
    host.core.onMesh((status: MeshStatus) => {
      this.onStatus(status);
    });
  }

  onCoreConnected(): void {
    this.coreConnected = true;
    this.watchError = '';
    this.lastError = '';
    this.refresh();
  }

  onCoreDisconnected(): void {
    this.coreConnected = false;
    this.status = null;
    this.loginPending = false;
    this.inboundBusy = false;
    this.pingBusyAddr = '';
    this.render();
  }

  dispose(): void {
    this.clearLoginTimer();
  }

  // ---- derived views ------------------------------------------------------

  ownPeer(): MeshPeerInfo | null {
    return this.status !== null ? parseOwnPeer(this.status.own) : null;
  }

  peers(): MeshPeerInfo[] {
    return this.status !== null ? parsePeerList(this.status.peers) : [];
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
    this.status = status;
    if (status.state !== 'needsLogin') {
      this.loginPending = false;
      this.clearLoginTimer();
    } else if (status.login.state !== 'fetching') {
      this.loginPending = false;
      this.clearLoginTimer();
    }
    this.watchError = '';
    this.render();
  }

  /** Re-opens mesh.watch (when enabled) and reads mesh.status. */
  async refresh(): Promise<void> {
    const core: ConcordCore = ConcordCore.get();
    if (!core.isConnected() || this.host === null) {
      this.status = null;
      this.render();
      return;
    }
    try {
      if (this.settings.enable) {
        await core.watchMesh(MeshApi.NETWORK);
      }
      const st: MeshStatus | null = await MeshApi.status();
      if (st !== null) {
        this.status = st;
        if (st.state !== 'needsLogin') {
          this.loginPending = false;
          this.clearLoginTimer();
        }
      }
      this.watchError = '';
    } catch (err) {
      this.watchError = MeshApi.errorMessage(err as Object);
    }
    this.render();
  }

  // ---- settings -----------------------------------------------------------

  /**
   * Persists `next`; when the inbound table changed and the core is connected,
   * re-applies the selected profile with the new tailscaleInbound. Enable /
   * identity changes only re-open the watch here — the `mesh.tailscale` block
   * itself belongs to the profile compose (toCoreParams()) a profile apply sends.
   */
  async setSettings(next: TailscaleSettings): Promise<boolean> {
    const prev: TailscaleSettings = this.settings;
    const inboundChanged: boolean = !prev.sameInbound(next);
    const enableChanged: boolean = prev.enable !== next.enable;
    this.settings = next.copy();
    this.settings.save();
    this.lastError = '';
    if (enableChanged) {
      this.status = null;
      if (!this.settings.enable) {
        this.loginPending = false;
        this.clearLoginTimer();
        if (this.coreConnected) {
          ConcordCore.get().unwatch('mesh');
        }
      }
    }
    if (inboundChanged && this.coreConnected) {
      this.inboundBusy = true;
      this.render();
      try {
        await MeshApi.applyTailscaleInbound(this.settings.inboundTcp, this.settings.inboundUdp);
      } catch (err) {
        this.lastError = MeshApi.errorMessage(err as Object);
      }
      this.inboundBusy = false;
    }
    if (enableChanged || inboundChanged) {
      await this.refresh();
    } else {
      this.render();
    }
    return this.lastError === '';
  }

  // ---- actions ------------------------------------------------------------

  /** mesh.login {network} — the link arrives in status.login {state:"ready", url}. */
  async signIn(): Promise<void> {
    if (!this.coreConnected || this.loginPending) {
      return;
    }
    const st: MeshStatus | null = this.status;
    if (st === null || st.state !== 'needsLogin') {
      return;
    }
    this.loginPending = true;
    this.lastError = '';
    this.armLoginTimer();
    this.render();
    try {
      await MeshApi.login();
    } catch (err) {
      this.lastError = MeshApi.errorMessage(err as Object);
      this.loginPending = false;
      this.clearLoginTimer();
    }
    this.render();
  }

  /** mesh.logout {network}. */
  async signOut(): Promise<void> {
    if (!this.coreConnected) {
      return;
    }
    this.lastError = '';
    this.render();
    try {
      await MeshApi.logout();
      await this.refresh();
    } catch (err) {
      this.lastError = MeshApi.errorMessage(err as Object);
      this.render();
    }
  }

  /**
   * mesh.setExitNode {network, exitNode}: `addr` is the peer's first address,
   * '' for no exit node. Remembers the choice in settings.exitNode on success.
   */
  async selectExitNode(addr: string, label: string): Promise<void> {
    if (!this.coreConnected || this.exiting) {
      return;
    }
    this.exiting = true;
    this.exitPendingLabel = addr === '' ? '' : label;
    this.lastError = '';
    this.render();
    try {
      await MeshApi.setExitNode(addr);
      this.settings.exitNode = addr;
      this.settings.save();
      await this.refresh();
    } catch (err) {
      this.lastError = MeshApi.errorMessage(err as Object);
    }
    this.exiting = false;
    this.exitPendingLabel = '';
    this.render();
  }

  /** mesh.ping {network, addr, timeoutMs} for one peer address. */
  async pingPeer(addr: string): Promise<void> {
    if (!this.coreConnected || addr === '' || this.pingBusyAddr !== '') {
      return;
    }
    this.pingBusyAddr = addr;
    this.pingErrors.delete(addr);
    this.render();
    try {
      const result: MeshPingResult | null = await MeshApi.ping(addr, 5000);
      if (result !== null) {
        this.pingResults.set(addr, result);
      }
    } catch (err) {
      this.pingErrors.set(addr, MeshApi.errorMessage(err as Object));
    }
    this.pingBusyAddr = '';
    this.render();
  }

  dismissError(): void {
    this.lastError = '';
    this.render();
  }

  private armLoginTimer(): void {
    this.clearLoginTimer();
    this.loginTimer = setTimeout(() => {
      this.loginTimer = -1;
      if (this.loginPending) {
        this.loginPending = false;
        this.render();
      }
    }, LOGIN_LINK_TIMEOUT_MS);
  }

  private clearLoginTimer(): void {
    if (this.loginTimer >= 0) {
      clearTimeout(this.loginTimer);
      this.loginTimer = -1;
    }
  }

  private render(): void {
    this.revision++;
    if (this.host !== null) {
      this.host.requestRender();
    }
  }
}
