/**
 * Developer page (FlClash `views/developer.dart`).
 *
 * Gated by the `developerMode` pref (SettingsStore). Options:
 *  - message test     (banner level sample)
 *  - logs test        (inject 1000 log rows into AppStore.logs, capped 500)
 *  - crash test       (`debug.crash` RPC after confirmation; only when the
 *                      core session is connected)
 *  - release memory   (`core.releaseMemory` RPC)
 *  - clear data       (delete app-local persisted json files after confirm)
 *  - prune cache      (remove backup temp/stage archives)
 *  - reset disclaimer (forget acceptedDisclaimerVersion to re-test first run)
 *
 * Also reachable: 5 quick taps on the About logo switches developerMode on
 * (FlClash `_DeveloperModeDetector`).
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { SettingsStore } from '../../services/SettingsStore';
import { AppStore, MAX_LOGS } from '../../services/AppStore';
import { ConcordCore } from '../../services/ConcordCore';
import { BackupApi } from '../../services/BackupApi';
import { DisclaimerStore } from '../../services/DisclaimerStore';
import { LogItem, RpcError } from '../../services/Models';
import { PREF_DEVELOPER_MODE } from '../../services/models/ToolsModels';
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { ListRow } from '../common/ListRow';
import { SwitchRow } from '../common/SwitchRow';
import { AppDialog } from '../common/Dialog';

@Component
export struct DeveloperPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State developerMode: boolean = false;
  @State coreConnected: boolean = false;
  @State banner: string = '';
  @State bannerError: boolean = false;
  @State showCrashConfirm: boolean = false;
  @State showClearConfirm: boolean = false;
  private filesDir: string = '';
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    const ctx: common.Context | undefined = this.hostContext();
    if (ctx !== undefined) {
      this.filesDir = ctx.filesDir;
      SettingsStore.get().init(ctx.filesDir);
    }
    this.developerMode = SettingsStore.get().getBoolean(PREF_DEVELOPER_MODE, false);
    this.coreConnected = AppStore.get().coreState === 'connected';
    this.unsub = AppStore.get().subscribe(() => {
      const connected: boolean = AppStore.get().coreState === 'connected';
      if (connected !== this.coreConnected) {
        this.coreConnected = connected;
      }
    });
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private hostContext(): common.Context | undefined {
    try {
      return this.getUIContext().getHostContext();
    } catch (err) {
      return undefined;
    }
  }

  private setBanner(text: string, error: boolean): void {
    this.banner = text;
    this.bannerError = error;
  }

  private toggleDeveloperMode(value: boolean): void {
    this.developerMode = value;
    SettingsStore.get().setBoolean(PREF_DEVELOPER_MODE, value);
  }

  private messageTest(): void {
    const levels: string[] = ['info', 'success', 'warning', 'error'];
    let out: string = '';
    for (let i = 0; i < levels.length; i++) {
      out += (i > 0 ? ' | ' : '') + levels[i] + ': ' + Strings.t(K.messageTestTip);
    }
    this.setBanner(out, false);
  }

  private logsTest(): void {
    const store: AppStore = AppStore.get();
    const now: number = Date.now();
    for (let i = 0; i < 1000; i++) {
      const msg: string = `[${i}] test log entry ${now}`;
      const item: LogItem = { time: now, level: 'info', message: msg, text: msg };
      store.logs.push(item);
    }
    while (store.logs.length > MAX_LOGS) {
      store.logs.shift();
    }
    store.notify();
    this.setBanner(`${Strings.t(K.logsTest)}: ${store.logs.length}`, false);
  }

  private async crashCore(): Promise<void> {
    try {
      await ConcordCore.get().request('debug.crash', null, 3000);
      this.setBanner('debug.crash sent', false);
    } catch (err) {
      const e = err as RpcError;
      this.setBanner('debug.crash: ' + (e.message !== undefined ? e.message : String(err)), true);
    }
  }

  private async releaseMemory(): Promise<void> {
    try {
      await ConcordCore.get().request('core.releaseMemory', null, 5000);
      this.setBanner(Strings.t(K.releaseMemory), false);
    } catch (err) {
      const e = err as RpcError;
      this.setBanner(Strings.t(K.releaseMemoryFailed) + (e.message !== undefined ? ' (' + e.message + ')' : ''), true);
    }
  }

  private removeTree(path: string): void {
    try {
      if (!fs.accessSync(path)) {
        return;
      }
      if (fs.statSync(path).isDirectory()) {
        const names: string[] = fs.listFileSync(path);
        for (let i = 0; i < names.length; i++) {
          this.removeTree(path + '/' + names[i]);
        }
        fs.rmdirSync(path);
      } else {
        fs.unlinkSync(path);
      }
    } catch (err) {
      // best effort
    }
  }

  private clearData(): void {
    if (this.filesDir === '') {
      return;
    }
    const names: string[] = ['settings.json', 'profiles.json', 'prefs.json', 'access-control.json'];
    for (let i = 0; i < names.length; i++) {
      this.removeTree(this.filesDir + '/' + names[i]);
    }
    this.removeTree(this.filesDir + '/profiles');
    this.setBanner(Strings.t(K.clearData) + ' — restart the app to reload defaults', false);
  }

  private pruneCache(): void {
    BackupApi.pruneCache(this.filesDir);
    this.setBanner(Strings.t(K.pruneCache), false);
  }

  private resetDisclaimer(): void {
    DisclaimerStore.reset();
    this.setBanner('acceptedDisclaimerVersion cleared', false);
  }

  build() {
    Stack() {
      Scroll() {
        Column() {
          if (this.banner !== '') {
            Column() {
              Card({ inset: 12, fill: 'container' }) {
                Text(this.banner)
                  .fontSize(this.theme.scaled(13))
                  .fontColor(this.bannerError ? this.theme.colors.error : this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .width('100%')
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 8 })
          }

          SectionHeader({ title: Strings.t(K.developerMode), inset: 18 })
          Column() {
            Card({ inset: 12 }) {
              SwitchRow({
                title: Strings.t(K.developerMode),
                subtitle: Strings.t(K.developerModeEnableTip),
                isOn: this.developerMode,
                onToggle: (value: boolean) => {
                  this.toggleDeveloperMode(value);
                }
              })
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16 })

          if (this.developerMode) {
            SectionHeader({ title: Strings.t(K.options), inset: 18 })
            Column() {
              Card({ inset: 12 }) {
                Column() {
                  ListRow({
                    title: Strings.t(K.messageTest),
                    showChevron: false,
                    onTap: () => {
                      this.messageTest();
                    }
                  })
                  Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
                  ListRow({
                    title: Strings.t(K.logsTest),
                    showChevron: false,
                    onTap: () => {
                      this.logsTest();
                    }
                  })
                  Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
                  ListRow({
                    title: Strings.t(K.crashTest),
                    subtitle: this.coreConnected ? '' : Strings.t(K.serviceComingSoon),
                    showChevron: false,
                    disabled: !this.coreConnected,
                    destructive: true,
                    onTap: () => {
                      this.showCrashConfirm = true;
                    }
                  })
                  Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
                  ListRow({
                    title: Strings.t(K.releaseMemory),
                    showChevron: false,
                    disabled: !this.coreConnected,
                    onTap: () => {
                      this.releaseMemory();
                    }
                  })
                  Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
                  ListRow({
                    title: Strings.t(K.clearData),
                    showChevron: false,
                    destructive: true,
                    onTap: () => {
                      this.showClearConfirm = true;
                    }
                  })
                  Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
                  ListRow({
                    title: Strings.t(K.pruneCache),
                    showChevron: false,
                    onTap: () => {
                      this.pruneCache();
                    }
                  })
                  Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
                  ListRow({
                    title: 'Reset disclaimer consent',
                    showChevron: false,
                    onTap: () => {
                      this.resetDisclaimer();
                    }
                  })
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16 })
          }
        }
        .width('100%')
        .padding({ bottom: 28 })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      AppDialog({
        show: $showCrashConfirm,
        title: Strings.t(K.crashTest),
        message: Strings.t(K.confirmForceCrashCore),
        confirmText: Strings.t(K.confirm),
        cancelText: Strings.t(K.cancel),
        destructive: true,
        onConfirm: () => {
          this.crashCore();
        }
      })
      AppDialog({
        show: $showClearConfirm,
        title: Strings.t(K.clearData),
        message: Strings.t(K.confirmClearAllData),
        confirmText: Strings.t(K.clearData),
        cancelText: Strings.t(K.cancel),
        destructive: true,
        onConfirm: () => {
          this.clearData();
        }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
