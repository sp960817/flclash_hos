import { connection } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { SettingsStore } from './SettingsStore';
import { AppStore } from './AppStore';
import { VpnManager } from './VpnManager';

export const ON_DEMAND_PREF: string = 'settings.onDemand';

export class OnDemand {
  private static watch: connection.NetConnection | null = null;
  private static timer: number = -1;
  private static last: string = '';
  private static busy: boolean = false;

  static foreground(active: boolean): void {
    if (!active) {
      const old = OnDemand.watch;
      OnDemand.watch = null;
      if (OnDemand.timer !== -1) {
        clearTimeout(OnDemand.timer);
        OnDemand.timer = -1;
      }
      if (old) {
        try {
          old.unregister(() => {});
        } catch (err) {}
      }
      return;
    }
    if (OnDemand.watch !== null) {
      return;
    }
    try {
      const watch = connection.createNetConnection();
      OnDemand.watch = watch;
      watch.on('netConnectionPropertiesChange', () => {
        if (OnDemand.watch === watch) {
          OnDemand.schedule();
        }
      });
      watch.register((err: BusinessError) => {
        if (OnDemand.watch === watch && err) {
          OnDemand.watch = null;
          AppStorage.setOrCreate('demandError', err.message);
        }
      });
      OnDemand.schedule();
    } catch (err) {
      OnDemand.watch = null;
      AppStorage.setOrCreate('demandError', String(err));
    }
  }

  static changed(): void {
    OnDemand.last = '';
    OnDemand.schedule();
  }

  private static schedule(): void {
    if (OnDemand.timer !== -1) {
      clearTimeout(OnDemand.timer);
    }
    OnDemand.timer = setTimeout(() => {
      OnDemand.timer = -1;
      OnDemand.reconcile();
    }, 750);
  }

  private static async reconcile(): Promise<void> {
    const prefs = SettingsStore.get();
    if (!OnDemand.watch || !prefs.isReady() || !prefs.getBoolean(ON_DEMAND_PREF, false)) {
      return;
    }
    try {
      const net = connection.getDefaultNetSync();
      if (!net.netId) {
        return;
      }
      const types = connection.getNetCapabilitiesSync(net).bearerTypes;
      if (types.includes(connection.NetBearType.BEARER_VPN)) {
        return;
      }
      const kind = types.includes(connection.NetBearType.BEARER_WIFI) ? 'wifi' :
        types.includes(connection.NetBearType.BEARER_CELLULAR) ? 'mobile' :
        types.includes(connection.NetBearType.BEARER_ETHERNET) ? 'ethernet' : '';
      if (!kind) {
        return;
      }
      const action = prefs.getString(ON_DEMAND_PREF + '.' + kind, 'manual');
      const key = kind + ':' + net.netId.toString() + ':' + action;
      if (key === OnDemand.last) {
        return;
      }
      const store = AppStore.get();
      if (OnDemand.busy || store.vpnStopping) {
        OnDemand.schedule();
        return;
      }
      // Act only once per transition. A manual change on this link wins.
      OnDemand.last = key;
      OnDemand.busy = true;
      try {
        if (action === 'run' && !store.vpnActive) {
          await VpnManager.start();
        } else if (action === 'pause' && store.vpnActive) {
          await VpnManager.stop();
        }
        AppStorage.setOrCreate('demandError', '');
      } finally {
        OnDemand.busy = false;
      }
    } catch (err) {
      AppStorage.setOrCreate('demandError', String(err));
    }
  }
}
