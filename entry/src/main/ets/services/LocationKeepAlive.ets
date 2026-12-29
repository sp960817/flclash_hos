import { abilityAccessCtrl, common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { geoLocationManager } from '@kit.LocationKit';
import { AppStore } from './AppStore';
import { SettingsStore } from './SettingsStore';

const PREF = 'settings.locationKeepAlive';
const PERMISSION = 'ohos.permission.APPROXIMATELY_LOCATION';

// Owned by EntryAbility. Never request permission on VPN start or on foreground.
class LocationKeepAlive {
  private context?: common.UIAbilityContext;
  private unsubscribe?: () => void;
  private enabled = false;
  private vpn = false;
  private foreground = false;
  private task?: number;
  private queue: Promise<void> = Promise.resolve();
  private readonly ignorePosition = (): void => {};
  private readonly cancelled = (event: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
    if (event.id === this.task) {
      this.task = undefined;
      this.owner = undefined;
      this.unsubscribeLocation();
      this.disable('keepAliveCancelled');
    }
  };

  bind(context: common.UIAbilityContext): void {
    this.context = context;
    this.enabled = SettingsStore.get().getBoolean(PREF, false);
    AppStorage.setOrCreate('locationKeepAlive', this.enabled);
    AppStorage.setOrCreate('locationKeepAliveStatus', '');
    const store = AppStore.get();
    const update = (): void => {
      const active = store.vpnActive && store.coreOwner === 'extension';
      if (this.vpn !== active) {
        this.vpn = active;
        this.sync();
      }
    };
    this.unsubscribe = store.subscribe(update, ['core']);
    update();
  }

  setForeground(value: boolean): void {
    this.foreground = value;
    if (value) {
      this.sync();
    }
  }

  destroy(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.context = undefined;
    this.foreground = false;
    this.vpn = false;
    this.sync();
  }

  async toggle(value: boolean): Promise<void> {
    const context = this.context;
    if (!context) {
      return;
    }
    if (!value) {
      this.disable('');
      return;
    }
    AppStorage.setOrCreate('locationKeepAlivePending', true);
    try {
      const result = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context, [PERMISSION]);
      if (context !== this.context) {
        return;
      }
      if (result.authResults[0] !== 0) {
        this.disable('keepAlivePermission');
        return;
      }
      this.enabled = true;
      SettingsStore.get().setBoolean(PREF, true);
      AppStorage.setOrCreate('locationKeepAlive', true);
      AppStorage.setOrCreate('locationKeepAliveStatus', '');
      this.sync();
    } catch {
      this.disable('keepAlivePermission');
    } finally {
      AppStorage.setOrCreate('locationKeepAlivePending', false);
    }
  }

  private disable(reason: string): void {
    this.enabled = false;
    SettingsStore.get().setBoolean(PREF, false);
    AppStorage.setOrCreate('locationKeepAlive', false);
    AppStorage.setOrCreate('locationKeepAliveStatus', reason);
    this.sync();
  }

  private unsubscribeLocation(): void {
    try {
      if (canIUse('SystemCapability.Location.Location.Core')) {
        geoLocationManager.off('locationChange', this.ignorePosition);
      }
    } catch {
      // The system may have already revoked location access.
    }
    try {
      backgroundTaskManager.off('continuousTaskCancel', this.cancelled);
    } catch {
      // Registration may have failed during startup.
    }
  }

  // Serialize changes so a disconnect during start also releases the returned task.
  private sync(): void {
    const context = this.context;
    const run = this.enabled && this.vpn && context !== undefined;
    this.queue = this.queue.then(async () => {
      if (!run) {
        await this.stop();
      } else if (context && context === this.context && this.enabled && this.vpn && this.foreground
        && this.task === undefined) {
        await this.start(context);
      }
    }).catch(() => {
      AppStorage.setOrCreate('locationKeepAliveStatus', 'keepAliveFailed');
    });
  }

  private owner?: common.UIAbilityContext;

  private async start(context: common.UIAbilityContext): Promise<void> {
    try {
      const agent = await wantAgent.getWantAgent({
        wants: [{ bundleName: context.applicationInfo.name, abilityName: context.abilityInfo.name }],
        operationType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      // If the app went to background while the WantAgent was resolving, do
      // not register listeners or request a new task. An already-requested
      // task (after startBackgroundRunning below) is kept across background.
      if (!this.foreground || !this.enabled || !this.vpn || context !== this.context) {
        return;
      }
      if (!canIUse('SystemCapability.Location.Location.Core') || !geoLocationManager.isLocationEnabled()) {
        this.disable('keepAlivePermission');
        return;
      }
      backgroundTaskManager.on('continuousTaskCancel', this.cancelled);
      geoLocationManager.on('locationChange', {
        interval: 15,
        locationScenario: geoLocationManager.PowerConsumptionScenario.LOW_POWER_CONSUMPTION
      }, this.ignorePosition);
      const request = new backgroundTaskManager.ContinuousTaskRequest();
      request.backgroundTaskModes = [backgroundTaskManager.BackgroundTaskMode.MODE_LOCATION];
      request.backgroundTaskSubmodes = [backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_NORMAL_NOTIFICATION];
      request.wantAgent = agent;
      const info = await backgroundTaskManager.startBackgroundRunning(context, request);
      if (!this.enabled || !this.vpn || context !== this.context) {
        // Destroy, disable or VPN disconnect raced with the system call:
        // release the task instead of leaving an orphaned task behind. A
        // foreground -> background change alone keeps the keepalive running.
        this.unsubscribeLocation();
        try {
          if (info.continuousTaskId !== undefined) {
            await backgroundTaskManager.stopBackgroundRunning(context, info.continuousTaskId);
          } else {
            await backgroundTaskManager.stopBackgroundRunning(context);
          }
        } catch (stopErr) {
          // best effort; cancellation listener already detached
        }
        return;
      }
      this.owner = context;
      this.task = info.continuousTaskId;
      if (this.task === undefined) {
        await backgroundTaskManager.stopBackgroundRunning(context);
        throw new Error('Missing task ID');
      }
      AppStorage.setOrCreate('locationKeepAliveStatus', 'keepAliveRunning');
    } catch {
      this.unsubscribeLocation();
      this.disable('keepAliveFailed');
    }
  }

  private async stop(): Promise<void> {
    if (this.task === undefined || !this.owner) {
      return;
    }
    this.unsubscribeLocation();
    try {
      await backgroundTaskManager.stopBackgroundRunning(this.owner, this.task);
    } finally {
      this.task = undefined;
      this.owner = undefined;
    }
    AppStorage.setOrCreate('locationKeepAliveStatus', '');
  }
}

export const locationKeepAlive = new LocationKeepAlive();
