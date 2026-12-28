/**
 * UI-side control of the VPN extension ability.
 */
import { vpnExtension } from '@kit.NetworkKit';
import { Want } from '@kit.AbilityKit';

export const BUNDLE_NAME: string = 'com.flclash.harmony';
export const VPN_ABILITY: string = 'FlClashVpnExtension';

export class VpnManager {
  static want(): Want {
    return { bundleName: BUNDLE_NAME, abilityName: VPN_ABILITY };
  }

  static async start(): Promise<void> {
    await vpnExtension.startVpnExtensionAbility(VpnManager.want());
  }

  static async stop(): Promise<void> {
    await vpnExtension.stopVpnExtensionAbility(VpnManager.want());
  }
}
