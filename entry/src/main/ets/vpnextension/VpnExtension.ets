/**
 * FlClash VPN extension (type "vpn" in module.json5).
 *
 * Runs in its own process and OWNS the one Concord core whenever the VPN is
 * on (single-core rule, WS0):
 *
 *   onCreate:
 *     1. AppStore.init(filesDir, 'extension') → ConcordCore.startLocal(filesDir,
 *        publishSession=true): concord_start + concord_listen on
 *        filesDir/concord.sock, then the session file filesDir/concord-session.json
 *        {socket, token} is written for the UI process (connectExternal).
 *     2. Allocate VpnConnection, attempt process protection and install the socket callback.
 *     3. Apply the selected recipe while the physical network is still available.
 *     4. create(VpnConfig) → TUN fd, then reapply process protection.
 *     5. native.adoptFd(fd) → concord_adopt_fd → handle.
 *     6. tun.start {source:{kind:'inherited', handle}} → core starts the TUN and
 *        the engine; engine.start makes sure listeners are reconciled too.
 *
 *   onDestroy (teardown order per plan):
 *     tun.stop → engine.stop → remove session and socket → conn.destroy() → listenStop
 *     then exit this extension process: concord_listen_stop is final for the
 *     process ("a core listens once", crates/ffi/src/listen.rs), so the next
 *     VPN session must start in a fresh process with a fresh core.
 */
import { VpnExtensionAbility } from '@kit.NetworkKit';
import { vpnExtension } from '@kit.NetworkKit';
import { Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { process } from '@kit.ArkTS';
import native from 'libconcordbridge.so';
import { ConcordCore } from '../services/ConcordCore';
import { VpnDiagnostics } from '../services/VpnDiagnostics';
import { CoreSession } from '../services/CoreSession';
import { AppStore } from '../services/AppStore';
import { ProfilesState } from '../services/state/ProfilesState';
import { AccessPolicy } from '../services/AccessPolicy';
import { installIntegrationHooks } from '../services/IntegrationHooks';

const DOMAIN: number = 0x0f1c;
const TAG: string = 'FlClashVpnExtension';
/** Bounded wait for tun.stop/engine.stop during teardown so conn.destroy is never starved. */
const TEARDOWN_RPC_TIMEOUT_MS: number = 4000;

export default class FlClashVpnExtension extends VpnExtensionAbility {
  private conn: vpnExtension.VpnConnection | null = null;
  private core: ConcordCore = ConcordCore.get();
  private store: AppStore = AppStore.get();
  private cleanupTask: Promise<void> | null = null;
  private destroyed: boolean = false;
  private recoveryStopping: boolean = false;
  private tunFd: number = -1;
  private adoptedSession: string = '';
  private tunRequested: boolean = false;
  private listenerOwned: boolean = false;

  private lastDenial = 0;

  async onCreate(want: Want): Promise<void> {
    if (this.listenerOwned || this.destroyed || this.cleanupTask !== null) {
      return;
    }
    CoreSession.diagnosticId = 1 + Math.floor(Math.random() * 999999999);
    VpnDiagnostics.init(this.context.filesDir, true, CoreSession.diagnosticId);
    VpnDiagnostics.record('extCreate');
    hilog.info(DOMAIN, TAG, 'onCreate: starting extension-owned core + tunnel');
    try {
      await this.startTunnel();
    } catch (err) {
      if (this.destroyed) {
        return;
      }
      VpnDiagnostics.record('startFailed');
      hilog.error(DOMAIN, TAG, 'tunnel start failed');
      this.store.vpnActive = false;
      this.store.notify();
      await this.cleanup();
      if (!this.destroyed) {
        const now = CoreSession.read(this.context.filesDir);
        if (now?.diagnosticId && now.diagnosticId !== CoreSession.diagnosticId) {
          // A bundle-wide stop could revoke a replacement that already won.
          this.exitExtensionProcess();
        } else {
          await this.stopSelfExtension();
        }
      }
    }
  }

  private buildConfig(): vpnExtension.VpnConfig {
    const s = this.store.settings;
    const ipv6On = s.ipv6Enabled;
    const routes: vpnExtension.RouteInfo[] = [
      {
        interface: '',
        destination: { address: { address: '0.0.0.0', family: 1 }, prefixLength: 0 },
        gateway: { address: '', family: 1 },
        hasGateway: false,
        isDefaultRoute: true
      }
    ];
    const addresses: vpnExtension.LinkAddress[] = [
      { address: { address: s.ipv4Address, family: 1 }, prefixLength: 30 }
    ];
    const dns: string[] = [s.dnsServer, '172.19.0.2'];
    if (ipv6On) {
      addresses.push({ address: { address: 'fdfe:dcba:9876::1', family: 2 }, prefixLength: 126 });
      routes.push({
        interface: '',
        destination: { address: { address: '::', family: 2 }, prefixLength: 0 },
        gateway: { address: '', family: 2 },
        hasGateway: false,
        isDefaultRoute: true
      });
      dns.push('fdfe:dcba:9876::2');
    }
    // Per-app VPN (WS9 AccessPolicy): whitelist → trustedApplications,
    // blacklist → blockedApplications (mutually exclusive; absent when off/empty).
    try {
      AccessPolicy.get().init(this.context.filesDir);
      const policy = AccessPolicy.get().vpnPolicy();
      const trusted: string[] | undefined = policy.trustedApplications;
      const blocked: string[] | undefined = policy.blockedApplications;
      if (trusted !== undefined && trusted.length > 0) {
        return {
          addresses: addresses,
          routes: routes,
          dnsAddresses: dns,
          mtu: s.mtu,
          isIPv4Accepted: true,
          isIPv6Accepted: ipv6On,
          isBlocking: false,
          trustedApplications: trusted
        };
      }
      if (blocked !== undefined && blocked.length > 0) {
        return {
          addresses: addresses,
          routes: routes,
          dnsAddresses: dns,
          mtu: s.mtu,
          isIPv4Accepted: true,
          isIPv6Accepted: ipv6On,
          isBlocking: false,
          blockedApplications: blocked
        };
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'access policy unavailable, VPN proxies all apps');
    }
    return {
      addresses: addresses,
      routes: routes,
      dnsAddresses: dns,
      mtu: s.mtu,
      isIPv4Accepted: true,
      isIPv6Accepted: ipv6On,
      isBlocking: false
    };
  }

  private async startTunnel(): Promise<void> {
    // 1. This process owns the core: load persisted state, start concord in-process,
    //    listen on filesDir/concord.sock and publish filesDir/concord-session.json
    //    for the UI process (concord-session {socket, token}).
    this.listenerOwned = true;
    await this.store.init(this.context.filesDir, 'extension');
    if (this.destroyed) {
      return;
    }
    if (!this.core.isConnected()) {
      throw new Error('Concord core did not start: ' + this.core.getDetail());
    }
    // Integration: WS2 OverrideState → WS3 RecipeHooks override provider, so the
    // recipe apply below carries this profile's WS2 overrides (dns/sniffer/ntp/…).
    installIntegrationHooks();

    // 2. Concord requires a platform host even for pre-TUN MMDB downloads.
    // Allocating the connection object does not yet redirect any traffic.
    const conn = vpnExtension.createVpnConnection(this.context);
    this.conn = conn;
    try {
      await conn.protectProcessNet();
    } catch (err) {
      // Some systems require a created tunnel. Retry immediately after create.
      hilog.warn(DOMAIN, TAG, 'protectProcessNet unavailable before TUN creation');
    }
    if (this.destroyed) {
      return;
    }
    const result = native.setProtectCallback((socketFd: number, requestId: number): void => {
      const current = (): boolean => !this.destroyed && this.cleanupTask === null && this.conn === conn;
      const denied = (): void => {
        native.finishProtect(requestId, false);
        if (current() && Date.now() - this.lastDenial >= 60000) {
          this.lastDenial = Date.now();
          VpnDiagnostics.record('protectDenied');
        }
      };
      if (!current()) {
        native.finishProtect(requestId, false);
        return;
      }
      try {
        conn.protect(socketFd).then(() => {
          native.finishProtect(requestId, current());
        }, denied);
      } catch {
        denied();
      }
    });
    if (result !== 0) {
      throw new Error('setProtectCallback failed: ' + result.toString());
    }

    // 3. Keep the physical network available for provider and geo downloads.
    // ProfilesState.attach restores metadata-only selections before the check.
    const profiles = ProfilesState.ensure();
    if (this.store.selectedProfileId !== '') {
      const applied = await profiles.applySelectedForCore();
      if (this.destroyed) {
        return;
      }
      if (!applied) {
        throw new Error('selected profile apply failed: ' + this.store.lastApplyError);
      }
      hilog.info(DOMAIN, TAG, 'selected profile applied');
    }

    // 4. Do not redirect traffic until the selected recipe has succeeded.
    const fd: number = await conn.create(this.buildConfig());
    if (this.destroyed) {
      // create may finish after teardown already tried to destroy the pending connection.
      if (this.conn === null) {
        await conn.destroy();
      }
      return;
    }
    this.tunFd = fd;
    hilog.info(DOMAIN, TAG, 'TUN created, fd=%d', fd);

    // 5. Exclude the whole extension process from the tunnel so every socket the
    //    core opens goes out over the physical network (API 22+).
    try {
      await conn.protectProcessNet();
      hilog.info(DOMAIN, TAG, 'protectProcessNet ok');
    } catch (err) {
      VpnDiagnostics.record('processDenied');
      hilog.warn(DOMAIN, TAG, 'protectProcessNet unavailable, relying on per-fd protect');
    }

    if (this.destroyed) {
      return;
    }
    // 6. Hand the TUN fd to concord (concord_adopt_fd registers the descriptor and
    //    returns its u64 handle).
    const session = native.adoptFd(fd);
    this.adoptedSession = session;
    const handle = Number(session);
    if (session === '' || !isFinite(handle) || handle <= 0) {
      throw new Error('concord_adopt_fd failed: ' + native.lastError());
    }
    hilog.info(DOMAIN, TAG, 'adoptFd handle=%d', handle);

    // 7. tun.start {source:{kind:'inherited', handle}} — starts the inherited TUN
    //    and the engine (concord engine/tun.rs start_inherited_tun → start_admitted).
    const s = this.store.settings;
    // TunStartParams.address entries are CIDR prefixes (concord crates/engine/src/tun.rs
    // parses each with Prefix::parse); dns entries are DNS server addresses.
    const addrs: string[] = [s.ipv4Address + '/30'];
    const dnsList: string[] = [s.dnsServer, '172.19.0.2'];
    if (s.ipv6Enabled) {
      addrs.push('fdfe:dcba:9876::1/126');
      dnsList.push('fdfe:dcba:9876::2');
    }
    try {
      // The pin serializes tun.start / tun.stop. Even if start is still
      // pending at destroy, enqueue stop behind it, never publish a late start.
      this.tunRequested = true;
      await this.core.tunStart(handle, s.mtu, addrs, dnsList);
      if (this.destroyed) {
        return;
      }
      hilog.info(DOMAIN, TAG, 'tun.start accepted handle=%d', handle);
    } catch (err) {
      const message = err instanceof Error ? err.message : 'tun.start failed';
      throw new Error('tun.start rejected: ' + message);
    }
    // tun.start is the running confirmation (it starts the inherited TUN and
    // engine). Stamp the session now, before engine.start, which may hang up
    // to its RPC timeout; otherwise the UI has no uptime for a running tunnel.
    if (!this.core.markTunnelRunning()) {
      throw new Error('session start time not persisted');
    }
    VpnDiagnostics.record('tunReady');
    this.store.vpnActive = true;
    this.store.notify();
    this.store.setCoreRecoveryHandler((): void => {
      this.stopUnresponsiveCore();
    });
    this.store.startTunnelMonitor();

    // 8. engine.start: reconcile listeners (mixed port etc.) under the running state.
    //    tun.start already started the engine when it was not running; this is idempotent.
    try {
      const started = await this.core.engineStart();
      hilog.info(DOMAIN, TAG, 'engine.start ok=%s', started ? 'true' : 'false');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'engine.start failed (tun.start already started the engine)');
    }

    if (this.destroyed) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'tunnel + core running');
  }

  /**
   * Stop TUN and engine, remove the session and socket before conn.destroy(),
   * then close the listener if the process is still alive.
   */
  private cleanup(): Promise<void> {
    // A rejected start and onDestroy may race. Only one teardown may
    // remove the session file and destroy the VPN connection.
    if (this.cleanupTask === null) {
      this.cleanupTask = this.teardown();
    }
    return this.cleanupTask;
  }

  /**
   * Controlled recovery for a core whose engine/owner IPC no longer answers:
   * never leave a zombie TUN up. Teardown (session/socket removal + TUN stop)
   * completes BEFORE conn.destroy(), because the system kills the process
   * ~3 ms after conn.destroy() resolves.
   */
  private stopUnresponsiveCore(): void {
    if (this.destroyed || this.recoveryStopping || this.cleanupTask !== null ||
      this.core.isConnected() || !this.core.ownsPublication()) {
      return;
    }
    this.recoveryStopping = true;
    hilog.warn(DOMAIN, TAG, 'owner IPC unavailable, stopping VPN, manual reconnect required');
    this.cleanup().then(() => {
      this.stopSelfExtension().then(() => {
        this.exitExtensionProcess();
      }, () => {
        this.exitExtensionProcess();
      });
    }, () => {
      this.exitExtensionProcess();
    });
  }

  private async withTeardownDeadline<T>(work: Promise<T>, ms: number): Promise<T> {
    let timer: number = -1;
    const timeout = new Promise<T>((_resolve: (v: T) => void, reject: (e: Error) => void) => {
      timer = setTimeout(() => {
        reject(new Error('teardown step timeout'));
      }, ms);
    });
    try {
      return await Promise.race([work, timeout]);
    } finally {
      clearTimeout(timer);
    }
  }

  private async teardown(): Promise<void> {
    this.store.stopTunnelMonitor();
    VpnDiagnostics.record('protectTotal', [native.protectFailures(false), native.protectFailures(true)]);
    try {
      native.clearProtectCallback();
    } catch (err) {
      // ignore
    }
    const rpcUp = this.core.isConnected();
    if (this.tunRequested && !rpcUp) {
      VpnDiagnostics.record('stopFailed');
    }
    if (this.tunRequested && rpcUp) {
      try {
        await this.withTeardownDeadline(this.core.tunStop(TEARDOWN_RPC_TIMEOUT_MS), TEARDOWN_RPC_TIMEOUT_MS + 500);
        VpnDiagnostics.record('tunStop');
        hilog.info(DOMAIN, TAG, 'tun.stop ok');
      } catch (err) {
        VpnDiagnostics.record('stopFailed');
        const message = err instanceof Error ? err.message : 'tun.stop failed';
        hilog.warn(DOMAIN, TAG, 'tun.stop failed: %s', message);
      }
    }
    this.tunRequested = false;
    if (rpcUp) {
      try {
        await this.withTeardownDeadline(this.core.engineStop(), TEARDOWN_RPC_TIMEOUT_MS + 1000);
        hilog.info(DOMAIN, TAG, 'engine.stop ok');
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'engine.stop failed');
      }
    }
    // Remove the hand-over file (+ socket) BEFORE conn.destroy(): the system
    // kills this extension process ~3 ms after conn.destroy() resolves, so
    // anything awaited after it (core.stop() -> CoreSession.clear) would never
    // run and a stale concord-session.json would survive teardown (the UI
    // process would then keep trying to dial a dead socket).
    if (this.core.clearPublication()) {
      hilog.info(DOMAIN, TAG, 'cleared owned session before conn.destroy');
    }
    // Publish local readiness drop before conn.destroy() for the same reason.
    this.store.vpnActive = false;
    this.store.notify();
    if (this.conn !== null) {
      try {
        await this.conn.destroy();
      } catch (err) {
        // already destroyed
      }
      this.conn = null;
    }
    this.tunFd = -1;
    this.adoptedSession = '';
    try {
      // listenStop + close the rpc session (session file already removed above).
      this.core.stop();
    } catch (err) {
      // ignore
    }
  }

  private async stopSelfExtension(): Promise<void> {
    try {
      if (this.destroyed) {
        return;
      }
      // conn.destroy() can yield long enough for another extension to publish.
      await CoreSession.stopIfVacant(this.context.filesDir, (): Promise<void> => {
        return vpnExtension.stopVpnExtensionAbility({
          bundleName: 'com.flclash.harmony', abilityName: 'FlClashVpnExtension'
        });
      });
    } catch (err) {
      // best effort
    }
  }

  onDestroy(): void {
    this.destroyed = true;
    VpnDiagnostics.record('extDestroy');
    hilog.info(DOMAIN, TAG, 'onDestroy: tearing down tunnel + core');
    this.cleanup().then(() => {
      this.exitExtensionProcess();
    }).catch(() => {
      this.exitExtensionProcess();
    });
  }

  /**
   * concord_listen_stop is final for a process's core ("a core listens once"):
   * a second concord_listen in the same process returns -7. Exit this
   * extension process after cleanup so the next VPN session gets a fresh core.
   */
  private exitExtensionProcess(): void {
    if (!this.listenerOwned) {
      return;
    }
    this.listenerOwned = false;
    try {
      setTimeout(() => {
        try {
          new process.ProcessManager().exit(0);
        } catch (err) {
          // process exit is best effort (e.g. in a test harness)
        }
      }, 200);
    } catch (err) {
      // ignore
    }
  }
}
