import { BusinessError } from '@kit.BasicServicesKit';
import { abilityAccessCtrl, common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { geoLocationManager } from '@kit.LocationKit';
import { AppStore } from './AppStore';
import { sessionUptimeMs } from './CoreSession';
import { SettingsStore } from './SettingsStore';
import { VpnDiagnostics } from './VpnDiagnostics';

const PREF = 'settings.locationKeepAlive';
const PERMISSION = 'ohos.permission.APPROXIMATELY_LOCATION';
const KEEPALIVE_GRACE_MS = 30000;
const LOCATION_INTERVAL_SECONDS = 7200;
const START_LIMIT_MS = 15000;
const MAX_RETRIES = 4;

// EntryAbility owns the only continuous task. Never queue teardown behind
// WantAgent, permission UI, the start RPC, or a previous stop RPC.
class LocationKeepAlive {
  private context?: common.UIAbilityContext;
  private unsubscribe?: () => void;
  private enabled = false;
  private vpn = false;
  private foreground = false;
  private stopEpoch = 0;
  private stopping = false;
  private dismissed = false;
  private sessionKey = '';
  private graceTimer = -1;
  private graceDeadline = 0;
  private retryTimer = -1;
  private startTimer = -1;
  private permissionTimer = -1;
  private retries = 0;
  private intent = 0;
  private attempt = 0;
  private requesting = false;
  private task?: number;
  private owner?: common.UIAbilityContext;
  private grantedAt = 0;
  private cancelled?: (event: backgroundTaskManager.ContinuousTaskCancelInfo) => void;
  private position?: () => void;

  bind(context: common.UIAbilityContext): void {
    if (this.context) {
      this.destroy();
    }
    this.context = context;
    this.enabled = SettingsStore.get().getBoolean(PREF, false);
    AppStorage.setOrCreate('locationKeepAlive', this.enabled);
    this.status('');
    const store = AppStore.get();
    this.stopEpoch = store.vpnStopEpoch;
    const update = (): void => {
      const active = store.tunReady;
      const stopped = this.stopEpoch !== store.vpnStopEpoch || (store.vpnStopping && !this.stopping);
      this.stopping = store.vpnStopping;
      const replaced = this.sessionKey !== store.vpnSessionKey;
      if (!stopped && !replaced && active === this.vpn) {
        return;
      }
      this.stopEpoch = store.vpnStopEpoch;
      this.sessionKey = store.vpnSessionKey;
      this.vpn = active;
      if (stopped) {
        this.cancelPermission();
      }
      if (stopped || (replaced && this.task === undefined)) {
        this.release();
      }
      if (stopped || replaced) {
        this.retries = 0;
      }
      this.sync();
    };
    this.unsubscribe = store.subscribe(update, ['core']);
    update();
  }

  setForeground(value: boolean): void {
    const resumed = value && !this.foreground;
    this.foreground = value;
    if (!value) {
      this.clearRetry();
      return;
    }
    if (resumed) {
      this.dismissed = false;
      this.retries = 0;
    }
    const issue = this.checkAccess();
    if (this.task !== undefined && issue !== '') {
      this.release();
      this.fail(issue);
      return;
    }
    this.sync();
  }

  refreshAccess(): void {
    this.clearRetry();
    this.setForeground(this.foreground);
  }

  private checkAccess(): string {
    let allowed = false;
    let location = false;
    try {
      if (this.context) {
        allowed = abilityAccessCtrl.createAtManager().checkAccessTokenSync(
          this.context.applicationInfo.accessTokenId, PERMISSION) === 0;
      }
      location = canIUse('SystemCapability.Location.Location.Core') && geoLocationManager.isLocationEnabled();
    } catch {
      // A missing capability or an unreadable switch cannot authorize a start.
    }
    AppStorage.setOrCreate('keepPermissionGranted', allowed);
    AppStorage.setOrCreate('keepLocationEnabled', location);
    return !allowed ? 'keepAlivePermission' : (!location ? 'keepAliveLocation' : '');
  }

  destroy(): void {
    this.unsubscribe?.();
    this.unsubscribe = undefined;
    this.cancelPermission();
    this.release();
    this.context = undefined;
    this.foreground = false;
    this.vpn = false;
    this.sessionKey = '';
    this.stopping = false;
    this.status('');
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
    this.cancelPermission();
    const intent = this.intent;
    this.dismissed = false;
    this.enabled = true;
    this.retries = 0;
    SettingsStore.get().setBoolean(PREF, true);
    AppStorage.setOrCreate('locationKeepAlive', true);
    if (!this.foreground || this.task !== undefined) {
      return;
    }
    this.status('keepAlivePending');
    AppStorage.setOrCreate('locationKeepAlivePending', true);
    this.permissionTimer = setTimeout(() => {
      if (intent === this.intent) {
        this.cancelPermission();
        this.fail('keepAlivePermission');
      }
    }, 60000);
    let granted = false;
    try {
      const result = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context, [PERMISSION]);
      granted = result.authResults[0] === 0;
    } catch {
      // Only the explicit off action can change the preference back to false.
    }
    if (intent !== this.intent || context !== this.context) {
      return;
    }
    this.cancelPermission();
    this.checkAccess();
    if (!granted) {
      this.fail('keepAlivePermission');
      return;
    }
    this.sync();
  }

  private cancelPermission(): void {
    this.intent++;
    clearTimeout(this.permissionTimer);
    this.permissionTimer = -1;
    AppStorage.setOrCreate('locationKeepAlivePending', false);
  }

  private disable(reason: string): void {
    this.cancelPermission();
    this.enabled = false;
    this.release();
    SettingsStore.get().setBoolean(PREF, false);
    AppStorage.setOrCreate('locationKeepAlive', false);
    this.status(reason);
  }

  private status(reason: string): void {
    AppStorage.setOrCreate('locationKeepAliveStatus', reason);
  }

  private clearRetry(): void {
    clearTimeout(this.retryTimer);
    this.retryTimer = -1;
    AppStorage.setOrCreate('keepRetrySeconds', 0);
  }

  private fail(reason: string, code: number = 0, detail: number = 0): void {
    this.status(reason);
    if (reason === 'keepAlivePermission') {
      VpnDiagnostics.record('keepPermission');
    } else if (reason === 'keepAliveLocation') {
      VpnDiagnostics.record('keepLocation');
    } else if (reason === 'keepAliveCancelled') {
      VpnDiagnostics.record('keepCancel', [code, detail]);
      // Respect notification dismissal. Retry only on a later foreground.
      if (code === 1 || code === 3 || detail === 3) {
        this.dismissed = true;
        return;
      }
    } else if (reason === 'keepAliveWaiting') {
      // A transient read error or a replacement observed ahead of the watcher.
    } else if (reason === 'keepAliveTimeout') {
      VpnDiagnostics.record('keepTimeout');
    } else {
      VpnDiagnostics.record('keepError', [code]);
    }
    if (!this.enabled || !this.foreground || !this.vpn || this.retries >= MAX_RETRIES ||
      this.retryTimer !== -1) {
      return;
    }
    const seconds = 5 * Math.pow(2, this.retries++);
    AppStorage.setOrCreate('keepRetrySeconds', seconds);
    this.retryTimer = setTimeout(() => {
      this.clearRetry();
      this.sync();
    }, seconds * 1000);
  }

  private clearGrace(): void {
    clearTimeout(this.graceTimer);
    this.graceTimer = -1;
    this.graceDeadline = 0;
  }

  private sync(): void {
    const context = this.context;
    if (!this.enabled || this.dismissed || !context || this.permissionTimer !== -1) {
      return;
    }
    // A suspended timer can be delivered after the first recovery callback.
    const now = sessionUptimeMs() || Date.now();
    if (this.graceDeadline > 0 && now >= this.graceDeadline) {
      this.release();
    }
    if (!this.vpn) {
      if (this.task === undefined) {
        this.release();
        this.status('keepAliveWaiting');
      } else if (this.graceTimer === -1) {
        this.status('keepAliveGrace');
        this.graceDeadline = now + KEEPALIVE_GRACE_MS;
        const timer = setTimeout(() => {
          if (this.graceTimer === timer && !this.vpn && this.context === context) {
            this.release();
            this.status('keepAliveWaiting');
          }
        }, KEEPALIVE_GRACE_MS);
        this.graceTimer = timer;
      }
      return;
    }
    this.clearGrace();
    if (this.task !== undefined) {
      this.status('keepAliveRunning');
    } else if (this.startTimer === -1 && this.retryTimer === -1) {
      if (this.foreground) {
        this.start(context);
      } else {
        this.status('keepAliveForeground');
      }
    }
  }

  private async start(context: common.UIAbilityContext): Promise<void> {
    const attempt = ++this.attempt;
    this.status('keepAlivePending');
    this.startTimer = setTimeout(() => {
      if (attempt === this.attempt) {
        this.release();
        this.fail('keepAliveTimeout');
      }
    }, START_LIMIT_MS);
    try {
      const agent = await wantAgent.getWantAgent({
        wants: [{ bundleName: context.applicationInfo.name, abilityName: context.abilityInfo.name }],
        operationType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      if (attempt !== this.attempt) {
        return;
      }
      if (!this.foreground || !this.enabled || !this.vpn || context !== this.context) {
        this.release();
        this.status('keepAliveForeground');
        return;
      }
      if (!AppStore.get().confirmTunnel(this.sessionKey)) {
        this.release();
        this.fail('keepAliveWaiting');
        return;
      }
      const issue = this.checkAccess();
      if (issue !== '') {
        this.release();
        this.fail(issue);
        return;
      }
      // A cancellation can precede delivery of the task ID.
      const early = new Map<number, backgroundTaskManager.ContinuousTaskCancelInfo>();
      this.cancelled = (event: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
        if (attempt !== this.attempt) {
          return;
        }
        if (this.task === undefined) {
          early.set(event.id, event);
        } else if (event.id === this.task) {
          if (Date.now() - this.grantedAt > 60000) {
            this.retries = 0;
          }
          this.task = undefined;
          this.release();
          this.fail('keepAliveCancelled', event.reason, event.detailedReason ?? 0);
        }
      };
      backgroundTaskManager.on('continuousTaskCancel', this.cancelled);
      this.position = (): void => {};
      geoLocationManager.on('locationChange', {
        interval: LOCATION_INTERVAL_SECONDS,
        locationScenario: geoLocationManager.PowerConsumptionScenario.LOW_POWER_CONSUMPTION
      }, this.position);
      const request = new backgroundTaskManager.ContinuousTaskRequest();
      request.backgroundTaskModes = [backgroundTaskManager.BackgroundTaskMode.MODE_LOCATION];
      request.backgroundTaskSubmodes = [backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_NORMAL_NOTIFICATION];
      request.wantAgent = agent;
      const session = VpnDiagnostics.session();
      VpnDiagnostics.record('keepRequest');
      this.requesting = true;
      const info = await backgroundTaskManager.startBackgroundRunning(context, request);
      const id = info.continuousTaskId;
      if (attempt !== this.attempt) {
        // A later attempt may already own another task. Never stop it by context.
        if (id !== undefined && id !== this.task) {
          this.stopTask(context, id, session);
        }
        return;
      }
      this.requesting = false;
      clearTimeout(this.startTimer);
      this.startTimer = -1;
      if (id === undefined) {
        this.stopTask(context);
        throw new Error('Missing task ID');
      }
      const cancellation = early.get(id);
      early.clear();
      if (cancellation) {
        this.release();
        this.fail('keepAliveCancelled', cancellation.reason, cancellation.detailedReason ?? 0);
        return;
      }
      this.owner = context;
      this.task = id;
      if (!AppStore.get().confirmTunnel(this.sessionKey)) {
        this.release();
        this.fail('keepAliveWaiting');
        return;
      }
      // Access can change while the system is granting the task. Background
      // alone is allowed, but invalid access requires releasing this exact ID.
      const grantIssue = this.checkAccess();
      if (grantIssue !== '') {
        this.release();
        this.fail(grantIssue);
        return;
      }
      this.grantedAt = Date.now();
      VpnDiagnostics.record('keepGranted');
      // Background alone preserves an already requested task.
      this.status('keepAliveRunning');
    } catch (err) {
      if (attempt === this.attempt) {
        this.release();
        this.fail('keepAliveFailed', err ? (err as BusinessError).code : -1);
      }
    }
  }

  private async stopTask(context: common.UIAbilityContext, id?: number,
    session: number = VpnDiagnostics.session()): Promise<void> {
    try {
      if (id !== undefined) {
        await backgroundTaskManager.stopBackgroundRunning(context, id);
      } else {
        await backgroundTaskManager.stopBackgroundRunning(context);
      }
      VpnDiagnostics.record('keepRelease', [], session);
    } catch {
      // A context-wide retry could stop a successor. Check the original ID
      // before retrying a failed stop, without tying up the lifecycle queue.
      try {
        if (id !== undefined) {
          const tasks = await backgroundTaskManager.getAllContinuousTasks(context);
          if (this.task === id || !tasks.some((t: backgroundTaskManager.ContinuousTaskInfo) =>
            t.continuousTaskId === id)) {
            return;
          }
          await backgroundTaskManager.stopBackgroundRunning(context, id);
          VpnDiagnostics.record('keepRelease', [], session);
          return;
        }
      } catch {
        // Report an unconfirmed release below.
      }
      VpnDiagnostics.record('keepStopError', [], session);
    }
  }

  private release(): void {
    this.attempt++;
    this.clearGrace();
    this.clearRetry();
    clearTimeout(this.startTimer);
    this.startTimer = -1;
    if (this.position) {
      try {
        geoLocationManager.off('locationChange', this.position);
      } catch {
        // Permission may already have been revoked.
      }
      this.position = undefined;
    }
    if (this.cancelled) {
      try {
        backgroundTaskManager.off('continuousTaskCancel', this.cancelled);
      } catch {
        // The task may have been cancelled by the system.
      }
      this.cancelled = undefined;
    }
    if (this.task !== undefined && this.owner) {
      this.stopTask(this.owner, this.task);
    } else if (this.requesting && this.context) {
      // This ability has no other continuous task. Cancel even if start hangs.
      this.stopTask(this.context);
    }
    this.requesting = false;
    this.task = undefined;
    this.owner = undefined;
  }
}

export const locationKeepAlive = new LocationKeepAlive();
