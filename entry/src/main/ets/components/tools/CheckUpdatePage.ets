/**
 * Check update page (FlClash `common/app_update.dart` + about `_AboutHero`
 * "Check update"): queries the GitHub releases API for
 * concord-net/FlClash, compares the tag with APP_VERSION as semver, shows the
 * release notes and opens the release page in the browser.
 *
 * Only stable/pre channel+autoCheckUpdate prefs are stored; downloading and
 * installing an update is not implemented (HarmonyOS apps update through the
 * store / a signed HAP install).
 */
import { bundleManager, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { SettingsStore } from '../../services/SettingsStore';
import { UpdateApi } from '../../services/UpdateApi';
import {
  APP_VERSION,
  GitHubRelease,
  PREF_AUTO_CHECK_UPDATE,
  PREF_UPDATE_CHANNEL,
  UpdateCheckResult
} from '../../services/models/ToolsModels';
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { SwitchRow } from '../common/SwitchRow';
import { SegmentedControl } from '../common/SegmentedControl';
import { ActionButton } from '../common/ActionButton';
import { LoadingRow } from '../common/LoadingRow';

@Component
export struct CheckUpdatePage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State currentVersion: string = APP_VERSION;
  @State autoCheck: boolean = true;
  @State channel: string = 'stable';
  @State checking: boolean = false;
  @State hasResult: boolean = false;
  @State result: UpdateCheckResult = new UpdateCheckResult();
  @State message: string = '';

  aboutToAppear(): void {
    const ctx: common.Context | undefined = this.hostContext();
    if (ctx !== undefined) {
      SettingsStore.get().init(ctx.filesDir);
    }
    this.autoCheck = SettingsStore.get().getBoolean(PREF_AUTO_CHECK_UPDATE, true);
    this.channel = SettingsStore.get().getString(PREF_UPDATE_CHANNEL, 'stable') === 'pre' ? 'pre' : 'stable';
    try {
      const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      if (info.versionName !== undefined && info.versionName !== '') {
        this.currentVersion = info.versionName;
      }
    } catch (err) {
      // keep APP_VERSION constant
    }
  }

  private hostContext(): common.Context | undefined {
    try {
      return this.getUIContext().getHostContext();
    } catch (err) {
      return undefined;
    }
  }

  private async check(): Promise<void> {
    this.checking = true;
    this.message = '';
    const res: UpdateCheckResult = await UpdateApi.checkForUpdate(this.currentVersion, this.channel);
    this.checking = false;
    this.result = res;
    this.hasResult = true;
  }

  private openUrl(url: string): void {
    if (url === '') {
      return;
    }
    const ctx = this.hostContext() as common.UIAbilityContext | undefined;
    if (ctx === undefined) {
      this.message = url;
      return;
    }
    ctx.openLink(url).catch((err: BusinessError) => {
      this.message = url;
    });
  }

  private statusText(): string {
    if (!this.result.ok) {
      return Strings.t(K.checkUpdateError) + (this.result.error !== '' ? ' (' + this.result.error + ')' : '');
    }
    if (this.result.hasUpdate) {
      return `${this.result.latestVersion} ← ${this.currentVersion}`;
    }
    return `${this.result.latestVersion} = ${this.currentVersion}`;
  }

  @Builder
  resultCard() {
    Card({ inset: 14, fill: 'container' }) {
      Column({ space: 8 }) {
        Text(this.statusText())
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.result.ok ? (this.result.hasUpdate ? this.theme.colors.primary : this.theme.colors.onSurface)
            : this.theme.colors.error)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
        if (this.result.release !== null) {
          Text((this.result.release as GitHubRelease).name !== '' ? (this.result.release as GitHubRelease).name
            : (this.result.release as GitHubRelease).tagName)
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
          if ((this.result.release as GitHubRelease).publishedAt !== '') {
            Text((this.result.release as GitHubRelease).publishedAt)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.outline)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
          }
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  build() {
    Scroll() {
      Column() {
        SectionHeader({ title: Strings.t(K.update), inset: 18 })
        Column({ space: 10 }) {
          Card({ inset: 14 }) {
            Column({ space: 6 }) {
              Row() {
                Text(Strings.t(K.about))
                  .fontSize(this.theme.scaled(14))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .layoutWeight(1)
                Text('v' + this.currentVersion)
                  .fontSize(this.theme.scaled(15))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
          }

          Card({ inset: 14 }) {
            Column({ space: 12 }) {
              SwitchRow({
                title: Strings.t(K.autoCheckUpdate),
                isOn: this.autoCheck,
                onToggle: (value: boolean) => {
                  this.autoCheck = value;
                  SettingsStore.get().setBoolean(PREF_AUTO_CHECK_UPDATE, value);
                }
              })
              Column({ space: 6 }) {
                Text(Strings.t(K.updateChannel))
                  .fontSize(this.theme.scaled(13))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .width('100%')
                SegmentedControl({
                  options: [Strings.t(K.updateChannelStable), Strings.t(K.updateChannelPre)],
                  values: ['stable', 'pre'],
                  selected: this.channel,
                  onSelect: (value: string) => {
                    this.channel = value;
                    SettingsStore.get().setString(PREF_UPDATE_CHANNEL, value);
                  }
                })
              }
              .width('100%')
              ActionButton({
                label: Strings.t(K.checkUpdate),
                variant: 'filled',
                stretch: true,
                icon: $r('app.media.ic_tools_update'),
                isEnabled: !this.checking,
                onTap: () => {
                  this.check();
                }
              })
            }
            .width('100%')
          }

          if (this.checking) {
            LoadingRow({ label: Strings.t(K.checkUpdate) })
          }
          if (this.hasResult) {
            this.resultCard()
            if (this.result.ok && this.result.hasUpdate && this.result.release !== null) {
              ActionButton({
                label: Strings.t(K.actionView),
                variant: 'tonal',
                stretch: true,
                onTap: () => {
                  this.openUrl((this.result.release as GitHubRelease).htmlUrl);
                }
              })
            }
            if (this.result.ok && this.result.release !== null && (this.result.release as GitHubRelease).body !== '') {
              Card({ inset: 14 }) {
                Column({ space: 6 }) {
                  Text('Release notes')
                    .fontSize(this.theme.scaled(13))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.theme.colors.onSurface)
                    .fontFamily(this.theme.fontFamily)
                    .width('100%')
                  Text((this.result.release as GitHubRelease).body)
                    .fontSize(this.theme.scaled(12))
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .fontFamily(this.theme.fontFamily)
                    .lineHeight(this.theme.scaled(18))
                    .width('100%')
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              }
            }
          }
          if (this.message !== '') {
            Text(this.message)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
      }
      .width('100%')
      .padding({ bottom: 28 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .backgroundColor(this.theme.colors.background)
  }
}
