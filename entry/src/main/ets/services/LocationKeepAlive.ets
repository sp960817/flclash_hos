import { abilityAccessCtrl, common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { geoLocationManager } from '@kit.LocationKit';
import { AppStore } from './AppStore';
import { SettingsStore } from './SettingsStore';

const PREF = 'settings.locationKeepAlive';
const PERMISSION = 'ohos.permission.APPROXIMATELY_LOCATION';
/** Bounded lifetime of an acquired task after its control link disappears. */
const KEEPALIVE_GRACE_MS = 30000;
const LOCATION_INTERVAL_SECONDS = 15;

// Owned by EntryAbility. Never request permission on VPN start or on foreground.
class LocationKeepAlive {
  private context?: common.UIAbilityContext;
  private unsubscribe?: () => void;
  private enabled = false;
  private vpn = false;
  private foreground = false;
  private stopEpoch = 0;
  private handledStopEpoch = 0;
  private sessionKey = '';
  private graceTimer: number = -1;
  private task?: number;
  private queue: Promise<void> = Promise.resolve();
  private readonly ignorePosition = (): void => {};
  private readonly cancelled = (event: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
    if (event.id === this.task) {
      this.clearGrace();
      this.task = undefined;
      this.owner = undefined;
      this.unsubscribeLocation();
      this.disable('keepAliveCancelled');
    }
  };

  bind(context: common.UIAbilityContext): void {
    const previousContext = this.context;
    this.context = context;
    if (previousContext !== context) {
      // A task acquired for an earlier context must not be reused or kept in
      // grace after rebinding; sync() releases it via its recorded owner.
      this.clearGrace();
    }
    this.enabled = SettingsStore.get().getBoolean(PREF, false);
    AppStorage.setOrCreate('locationKeepAlive', this.enabled);
    AppStorage.setOrCreate('locationKeepAliveStatus', '');
    const store = AppStore.get();
    const epoch = typeof store.vpnStopEpoch === 'number' ? store.vpnStopEpoch : 0;
    const key = typeof store.vpnSessionKey === 'string' ? store.vpnSessionKey : '';
    this.stopEpoch = epoch;
    this.handledStopEpoch = epoch;
    this.sessionKey = key;
    const update = (): void => {
      const active = store.vpnActive && store.coreOwner === 'extension';
      const nextEpoch = typeof store.vpnStopEpoch === 'number' ? store.vpnStopEpoch : 0;
      const nextKey = typeof store.vpnSessionKey === 'string' ? store.vpnSessionKey : '';
      const changed = this.vpn !== active || this.stopEpoch !== nextEpoch || this.sessionKey !== nextKey;
      if (this.stopEpoch !== nextEpoch) {
        // Real stop: release immediately, never wait for the grace timer.
        this.clearGrace();
      }
      this.vpn = active;
      this.stopEpoch = nextEpoch;
      this.sessionKey = nextKey;
      if (changed) {
        this.sync();
      }
    };
    this.unsubscribe = store.subscribe(update, ['core']);
    update();
    if (previousContext !== context) {
      this.sync();
    }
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
    this.clearGrace();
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
    this.clearGrace();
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

  private clearGrace(): void {
    if (this.graceTimer !== -1) {
      clearTimeout(this.graceTimer);
      this.graceTimer = -1;
    }
  }

  /**
   * Keeps a granted task alive across a short control-link loss (socket drop
   * or session replacement hand-over) but bounds the abnormal lifetime so an
   * extension that truly vanished cannot hold the location task forever.
   */
  private armGrace(context: common.UIAbilityContext): void {
    if (this.graceTimer !== -1) {
      return;
    }
    this.graceTimer = setTimeout(() => {
      this.graceTimer = -1;
      this.queue = this.queue.then(async () => {
        if (this.enabled && this.vpn && this.context === context) {
          return;
        }
        if (this.task === undefined) {
          return;
        }
        await this.stop();
      }).catch(() => {
        AppStorage.setOrCreate('locationKeepAliveStatus', 'keepAliveFailed');
      });
    }, KEEPALIVE_GRACE_MS);
  }

  // Serialize changes so a disconnect during start also releases the returned
  // task, and so grace expiry cannot race a real stop or a recovered session.
  private sync(): void {
    this.queue = this.queue.then(async () => {
      if (this.stopEpoch !== this.handledStopEpoch) {
        // Real stop/disable of the previous session: release immediately.
        this.handledStopEpoch = this.stopEpoch;
        this.clearGrace();
        await this.stop();
      }
      const context = this.context;
      if (!this.enabled || context === undefined) {
        this.clearGrace();
        await this.stop();
        return;
      }
      if (this.task !== undefined && this.owner !== context) {
        // Synchronous destroy + bind(new context) (or a context swap) leaves
        // the old task owned by the previous context: release it first, then
        // apply foreground rules to the new context.
        this.clearGrace();
        await this.stop();
      }
      if (!this.vpn) {
        // Short control drop or session replacement: retain an acquired task
        // for a bounded grace period; never request a new one in background.
        if (this.task !== undefined) {
          this.armGrace(context);
        } else {
          this.clearGrace();
        }
        return;
      }
      // Active session: cancel any pending grace and keep the granted task.
      // Only a foreground process may request a new task.
      this.clearGrace();
      if (this.foreground && this.task === undefined) {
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
        interval: LOCATION_INTERVAL_SECONDS,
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
    this.clearGrace();
    if (this.task === undefined) {
      return;
    }
    const owner = this.owner;
    this.unsubscribeLocation();
    try {
      if (owner !== undefined) {
        await backgroundTaskManager.stopBackgroundRunning(owner, this.task);
      } else if (this.context !== undefined) {
        await backgroundTaskManager.stopBackgroundRunning(this.context, this.task);
      }
    } finally {
      this.task = undefined;
      this.owner = undefined;
    }
    AppStorage.setOrCreate('locationKeepAliveStatus', '');
  }
}

export const locationKeepAlive = new LocationKeepAlive();
