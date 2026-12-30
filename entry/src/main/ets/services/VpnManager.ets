/**
 * UI-side control of the VPN extension ability (WS0: single-core hand-over).
 */
import { vpnExtension } from '@kit.NetworkKit';
import { Want } from '@kit.AbilityKit';
import { ConcordCore } from './ConcordCore';
import { AppStore } from './AppStore';

export const BUNDLE_NAME: string = 'com.flclash.harmony';
export const VPN_ABILITY: string = 'FlClashVpnExtension';

export class VpnManager {
  static want(): Want {
    return { bundleName: BUNDLE_NAME, abilityName: VPN_ABILITY };
  }

  /**
   * Starts the VPN extension. Single-core rule: the extension process owns the
   * one Concord core while the VPN is on, so the UI process retires its own
   * local core listener first (`concord_listen_stop`). The store monitor then
   * dials the extension's listener as soon as it publishes
   * `filesDir/concord-session.json` (`onVpnStartRequested` marks the UI state).
   */
  static async start(): Promise<void> {
    const core = ConcordCore.get();
    if (core.isLocalActive()) {
      core.releaseLocalForExtension();
    }
    await vpnExtension.startVpnExtensionAbility(VpnManager.want());
    AppStore.get().onVpnStartRequested();
  }

  static async stop(): Promise<void> {
    const store = AppStore.get();
    // Capture the target session identity before awaiting the extension; a
    // later disk read error must not make a replacement session look like it.
    const key = store.captureVpnStopKey();
    store.beginVpnStop(key);
    let accepted = false;
    try {
      await vpnExtension.stopVpnExtensionAbility(VpnManager.want());
      accepted = true;
    } finally {
      // Even a failed stop request means the UI must not keep claiming 运行中.
      store.onVpnStopRequested(accepted, key);
    }
  }
}
