import { OnDemand } from '../services/OnDemand';
import { VpnDiagnostics } from '../services/VpnDiagnostics';
import { locationKeepAlive } from '../services/LocationKeepAlive';
import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { AppStore } from '../services/AppStore';
import { installIntegrationHooks } from '../services/IntegrationHooks';
import { applyWindowChrome, enableImmersiveWindow } from '../services/WindowChrome';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launch: AbilityConstant.LaunchParam): void {
    VpnDiagnostics.init(this.context.filesDir, false);
    VpnDiagnostics.record('uiExit', [launch.lastExitReason]);
    AppStorage.setOrCreate('appForeground', true);
    // UI process (role 'ui'): dials the VPN extension's core when its
    // filesDir/concord-session.json exists, otherwise starts the local core
    // (single-core rule: at most one Concord core per filesDir).
    AppStore.get().init(this.context.filesDir, 'ui').catch(() => {
      // store surfaces the failure state itself
    });
    // Integration: WS2 OverrideState → WS3 RecipeHooks override provider.
    // Call after init() has bound filesDir so OverrideState loads overrides.json.
    installIntegrationHooks();
    locationKeepAlive.bind(this.context);
  }

  onForeground(): void {
    OnDemand.foreground(true);
    AppStore.get().setUiForeground(true);
    locationKeepAlive.setForeground(true);
    AppStorage.setOrCreate('appForeground', true);
    // Follow the extension's session file right away after returning to the app.
    AppStore.get().syncCoreOwner().catch(() => {
      // the 2 s owner monitor retries
    });
  }

  onBackground(): void {
    OnDemand.foreground(false);
    AppStore.get().setUiForeground(false);
    locationKeepAlive.setForeground(false);
    AppStorage.setOrCreate('appForeground', false);
  }

  onDestroy(): void {
    OnDemand.foreground(false);
    AppStorage.setOrCreate('appForeground', false);
    AppStore.get().setUiForeground(false);
    AppStore.get().stopOwnerMonitor();
    AppStore.get().stopExitEventWatch();
    locationKeepAlive.destroy();
    VpnDiagnostics.record('uiDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        return;
      }
    });
    windowStage.getMainWindow().then((mainWindow: window.Window) => {
      enableImmersiveWindow(mainWindow);
      applyWindowChrome(mainWindow, false);
    }).catch(() => {
      // The shell re-applies chrome once the UI context and theme are ready.
    });
  }
}
