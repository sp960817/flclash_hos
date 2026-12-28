/**
 * FlClash VPN extension (type "vpn" in module.json5).
 *
 * Runs in its own process. Responsibilities:
 *  1. start the Concord core in-process (libconcord.so NAPI) and connect the
 *     JSON-RPC session (ConcordCore/AppStore),
 *  2. create the TUN device through @ohos.net.vpnExtension.VpnConnection
 *     (addresses 172.19.0.1/30 + fdfe:dcba:9876::1/126, default routes 0.0.0.0/0 + ::/0),
 *  3. hand the TUN fd to the core (concord_adopt_fd) and start the engine,
 *  4. let concord's sockets bypass the tunnel: process-level protection via
 *     VpnConnection.protectProcessNet() (API 22+) plus the per-fd protect
 *     callback registered through concord_set_platform_host,
 *  5. tear everything down in onDestroy().
 *
 * NOTE: compile-verified only; there is no HarmonyOS device/emulator in the
 * build environment, so the on-device behaviour is untested.
 */
import { VpnExtensionAbility } from '@kit.NetworkKit';
import { vpnExtension } from '@kit.NetworkKit';
import { Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import native from 'libconcordbridge.so';
import { ConcordCore } from '../services/ConcordCore';
import { AppStore } from '../services/AppStore';
import { ProfileItem } from '../services/Models';

const DOMAIN: number = 0x0f1c;
const TAG: string = 'FlClashVpnExtension';

export default class FlClashVpnExtension extends VpnExtensionAbility {
  private conn: vpnExtension.VpnConnection | null = null;
  private core: ConcordCore = ConcordCore.get();
  private store: AppStore = AppStore.get();
  private destroyed: boolean = false;
  private tunFd: number = -1;
  private adoptedSession: string = '';

  async onCreate(want: Want): Promise<void> {
    hilog.info(DOMAIN, TAG, 'onCreate: starting core + tunnel');
    try {
      await this.startTunnel();
    } catch (err) {
      const message = err instanceof Error ? err.message : 'unknown error';
      hilog.error(DOMAIN, TAG, 'tunnel start failed: %{public}s', message);
      this.store.vpnActive = false;
      this.store.notify();
      await this.cleanup();
      await this.stopSelfExtension();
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
    // 1. Bring up the in-process core + RPC session and load persisted state.
    await this.store.init(this.context.filesDir);
    if (!this.core.isConnected()) {
      throw new Error('Concord core did not start: ' + this.core.getDetail());
    }

    // 2. Create the TUN device (returns its fd).
    const conn = vpnExtension.createVpnConnection(this.context);
    this.conn = conn;
    const fd: number = await conn.create(this.buildConfig());
    if (this.destroyed) {
      await conn.destroy();
      return;
    }
    this.tunFd = fd;
    hilog.info(DOMAIN, TAG, 'TUN created, fd=%{public}d', fd);

    // 3. Exclude the whole extension process from the tunnel so every socket the
    //    core opens goes out over the physical network (API 22+).
    try {
      await conn.protectProcessNet();
      hilog.info(DOMAIN, TAG, 'protectProcessNet ok');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'protectProcessNet unavailable, relying on per-fd protect');
    }

    // 4. Register the per-fd protect host callback with the core. The JS thread
    //    cannot await `conn.protect()` inside a synchronous callback, so the
    //    process-level protection above is the guarantee; per-fd protect is
    //    dispatched best-effort.
    try {
      native.setProtectCallback((socketFd: number): boolean => {
        if (this.conn !== null) {
          this.conn.protect(socketFd).catch(() => {
            // process-level protection still applies
          });
        }
        return true;
      });
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setProtectCallback failed');
    }

    // 5. Hand the TUN fd to concord (concord_adopt_fd registers the descriptor and
    //    returns its u64 handle), apply the selected profile, then attach the TUN
    //    with tun.start {source:{kind:'inherited', handle}} and start the engine.
    const session = native.adoptFd(fd);
    this.adoptedSession = session;
    const handle = Number(session);
    if (session === '' || !isFinite(handle) || handle <= 0) {
      throw new Error('concord_adopt_fd failed: ' + native.lastError());
    }
    hilog.info(DOMAIN, TAG, 'adoptFd handle=%{public}d', handle);

    const selected = this.store.profiles.find((p: ProfileItem) => p.id === this.store.selectedProfileId);
    if (selected !== undefined) {
      await this.store.applyProfile(selected.id);
    }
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
      await this.core.tunStart(handle, s.mtu, addrs, dnsList);
      hilog.info(DOMAIN, TAG, 'tun.start accepted handle=%{public}d', handle);
    } catch (err) {
      const message = err instanceof Error ? err.message : 'tun.start failed';
      throw new Error('tun.start rejected: ' + message);
    }
    this.store.vpnActive = true;
    this.store.notify();
    hilog.info(DOMAIN, TAG, 'tunnel + core running');
  }

  private async cleanup(): Promise<void> {
    try {
      native.clearProtectCallback();
    } catch (err) {
      // ignore
    }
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
      this.core.stop();
    } catch (err) {
      // ignore
    }
    this.store.vpnActive = false;
    this.store.notify();
  }

  private async stopSelfExtension(): Promise<void> {
    try {
      await vpnExtension.stopVpnExtensionAbility({ bundleName: 'com.flclash.harmony', abilityName: 'FlClashVpnExtension' });
    } catch (err) {
      // best effort
    }
  }

  onDestroy(): void {
    this.destroyed = true;
    hilog.info(DOMAIN, TAG, 'onDestroy: tearing down tunnel + core');
    this.cleanup().catch(() => {
      // cleanup is best effort on destroy
    });
  }
}
