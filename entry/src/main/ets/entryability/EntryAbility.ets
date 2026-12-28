import { UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { AppStore } from '../services/AppStore';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want): void {
    AppStorage.setOrCreate('appForeground', true);
    // Boot the store (loads settings/profiles, starts the in-process core when
    // libconcord.so is bundled, otherwise leaves the UI in "core not connected").
    AppStore.get().init(this.context.filesDir).catch(() => {
      // store surfaces the failure state itself
    });
  }

  onForeground(): void {
    AppStorage.setOrCreate('appForeground', true);
  }

  onBackground(): void {
    AppStorage.setOrCreate('appForeground', false);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        return;
      }
    });
  }
}
