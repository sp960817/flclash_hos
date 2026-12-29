/**
 * About page (FlClash `views/about.dart`).
 *
 *  - hero: app icon, name, version pill, GPL-3.0 pill, core pill
 *    (concord implementation + version from `core.capabilities`)
 *  - tap the logo 5× quickly → enables developerMode (FlClash
 *    `_DeveloperModeDetector`)
 *  - update section: autoCheckUpdate toggle, update channel, Check update
 *    button (pushes 'check_update' when available, else checks inline)
 *  - links: project / core / UI / Telegram (openLink → browser)
 *  - contributors: June2, Arue (app icon design)
 */
import { bundleManager, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { SettingsStore } from '../../services/SettingsStore';
import { ConcordCore } from '../../services/ConcordCore';
import { UpdateApi } from '../../services/UpdateApi';
import {
  APP_NAME,
  APP_VERSION,
  CORE_REPO,
  PREF_AUTO_CHECK_UPDATE,
  PREF_DEVELOPER_MODE,
  PREF_UPDATE_CHANNEL,
  UPSTREAM_REPO,
  UpdateCheckResult
} from '../../services/models/ToolsModels';
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { SegmentedControl } from '../common/SegmentedControl';
import { ActionButton } from '../common/ActionButton';
import { Glyph } from '../common/Glyph';
import { ToolsNav } from './ToolsNav';

class AboutLink {
  title: string = '';
  label: string = '';
  url: string = '';
  icon: Resource;

  constructor(title: string, label: string, url: string, icon: Resource) {
    this.title = title;
    this.label = label;
    this.url = url;
    this.icon = icon;
  }
}

@Component
export struct AboutPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State version: string = APP_VERSION;
  @State coreVersion: string = '';
  @State coreImplementation: string = '';
  @State autoCheck: boolean = true;
  @State channel: string = 'stable';
  @State banner: string = '';
  @State updateText: string = '';
  @State checking: boolean = false;
  private logoSize: number = 68;
  private taps: number = 0;
  private tapTimer: number = -1;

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
        this.version = info.versionName;
      }
    } catch (err) {
      // APP_VERSION constant fallback
    }
    this.loadCoreInfo();
  }

  aboutToDisappear(): void {
    this.taps = 0;
    if (this.tapTimer !== -1) {
      clearTimeout(this.tapTimer);
      this.tapTimer = -1;
    }
  }

  private hostContext(): common.Context | undefined {
    try {
      return this.getUIContext().getHostContext();
    } catch (err) {
      return undefined;
    }
  }

  private async loadCoreInfo(): Promise<void> {
    try {
      const raw: Object | null = await ConcordCore.get().capabilities();
      if (raw === null) {
        return;
      }
      const obj = raw as Record<string, Object>;
      const impl: Object | undefined = obj['implementation'];
      const ver: Object | undefined = obj['version'];
      if (typeof impl === 'string') {
        this.coreImplementation = impl as string;
      }
      if (typeof ver === 'string') {
        this.coreVersion = ver as string;
      }
    } catch (err) {
      // core not connected: pills show only the app version
    }
  }

  private logoPillText(): string {
    if (this.coreVersion === '' && this.coreImplementation === '') {
      return 'Concord';
    }
    const impl: string = this.coreImplementation !== '' ? this.coreImplementation : 'Concord';
    const ver: string = this.coreVersion !== '' ? ' ' + this.coreVersion : '';
    return impl + ver;
  }

  private onLogoTap(): void {
    this.taps++;
    if (this.taps >= 5) {
      this.taps = 0;
      if (this.tapTimer !== -1) {
        clearTimeout(this.tapTimer);
        this.tapTimer = -1;
      }
      SettingsStore.get().setBoolean(PREF_DEVELOPER_MODE, true);
      this.banner = Strings.t(K.developerModeEnableTip);
      return;
    }
    if (this.tapTimer !== -1) {
      clearTimeout(this.tapTimer);
    }
    this.tapTimer = setTimeout(() => {
      this.taps = 0;
      this.tapTimer = -1;
    }, 1000);
  }

  private openUrl(url: string): void {
    const ctx = this.hostContext() as common.UIAbilityContext | undefined;
    if (ctx === undefined) {
      this.banner = url;
      return;
    }
    ctx.openLink(url).catch((err: BusinessError) => {
      this.banner = url;
    });
  }

  private async checkUpdate(): Promise<void> {
    if (ToolsNav.open('check_update')) {
      return;
    }
    // No nav handler: check inline and show the outcome in the banner.
    this.checking = true;
    const res: UpdateCheckResult = await UpdateApi.checkForUpdate(this.version, this.channel);
    this.checking = false;
    if (!res.ok) {
      this.updateText = Strings.t(K.checkUpdateError) + ' (' + res.error + ')';
    } else if (res.hasUpdate) {
      this.updateText = res.latestVersion;
      this.openUrl(res.release !== null ? res.release.htmlUrl : '');
    } else {
      this.updateText = res.latestVersion + ' = ' + this.version;
    }
  }

  private links(): AboutLink[] {
    return [
      new AboutLink(Strings.t(K.project), 'github.com/' + UPSTREAM_REPO, 'https://github.com/' + UPSTREAM_REPO,
        $r('app.media.ic_tools_developer')),
      new AboutLink(Strings.t(K.core), 'github.com/' + CORE_REPO, 'https://github.com/' + CORE_REPO,
        $r('app.media.ic_tools_tun')),
      new AboutLink(Strings.t(K.ui), 'github.com/chen08209/prism_ui', 'https://github.com/chen08209/prism_ui',
        $r('app.media.ic_theme')),
      new AboutLink('Telegram', 't.me/FlClash', 'https://t.me/FlClash', $r('app.media.ic_tools_tailscale'))
    ];
  }

  private contributorNames(): string[] {
    return ['June2', 'Arue'];
  }

  @Builder
  pill(label: string, filled: boolean) {
    Text(label)
      .fontSize(this.theme.scaled(12))
      .fontWeight(FontWeight.Medium)
      .fontColor(filled ? this.theme.colors.onPrimary : this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 12, right: 12, top: 4, bottom: 4 })
      .borderRadius(12)
      .backgroundColor(filled ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
  }

  @Builder
  leadingTile(icon: Resource) {
    Stack({ alignContent: Alignment.Center }) {
      Glyph({ icon: icon, iconSize: 20, tint: this.theme.colors.onSurfaceVariant })
    }
    .width(40)
    .height(40)
    .borderRadius(12)
    .backgroundColor(this.theme.colors.surfaceContainer)
  }

  @Builder
  linkRow(link: AboutLink) {
    Row({ space: 12 }) {
      this.leadingTile(link.icon)

      Column({ space: 2 }) {
        Text(link.title)
          .fontSize(this.theme.scaled(16))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
        Text(link.label)
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(18).fontColor([this.theme.colors.outline])
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.openUrl(link.url);
    })
  }

  build() {
    Scroll() {
      Column() {
        // ---- hero ---------------------------------------------------------
        Column({ space: 8 }) {
          Stack({ alignContent: Alignment.Center }) {
            Image($r('app.media.app_icon'))
              .width(this.logoSize)
              .height(this.logoSize)
              .borderRadius(18)
              .objectFit(ImageFit.Cover)
          }
          .width(this.logoSize + 28)
          .height(this.logoSize + 28)
          .borderRadius(24)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.onLogoTap();
          })

          Text(APP_NAME)
            .fontSize(this.theme.scaled(22))
            .fontWeight(FontWeight.Bold)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .margin({ top: 12 })

          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Center }) {
            Column() {
              this.pill('v' + this.version, true)
            }
            .margin({ right: 8, bottom: 8 })

            Column() {
              this.pill('GPL-3.0', false)
            }
            .margin({ right: 8, bottom: 8 })

            Column() {
              this.pill(this.logoPillText(), false)
            }
            .margin({ right: 8, bottom: 8 })
          }
          .width('100%')

          Text(Strings.t(K.desc))
            .fontSize(this.theme.scaled(14))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(22))
            .textAlign(TextAlign.Center)
            .constraintSize({ maxWidth: 420 })
            .padding({ left: 8, right: 8, top: 8 })

          if (this.banner !== '') {
            Text(this.banner)
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.primary)
              .fontFamily(this.theme.fontFamily)
              .textAlign(TextAlign.Center)
          }

          Row() {
            ActionButton({
              label: Strings.t(K.checkUpdate),
              variant: 'tonal',
              icon: $r('app.media.ic_tools_update'),
              isEnabled: !this.checking,
              onTap: () => {
                this.checkUpdate();
              }
            })
          }
          .margin({ top: 8 })

          if (this.updateText !== '') {
            Text(this.updateText)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
          }
        }
        .width('100%')
        .padding({ top: 16, bottom: 8 })

        // ---- update prefs ---------------------------------------------------
        Column() {
          SectionHeader({ title: Strings.t(K.update), inset: 4 })
          Card({ inset: 12 }) {
            Column() {
              Row({ space: 12 }) {
                this.leadingTile($r('app.media.ic_tools_update'))
                Text(Strings.t(K.autoCheckUpdate))
                  .fontSize(this.theme.scaled(16))
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.autoCheck })
                  .selectedColor(this.theme.colors.primary)
                  .switchPointColor(this.theme.colors.onPrimary)
                  .onChange((value: boolean) => {
                    if (value !== this.autoCheck) {
                      this.autoCheck = value;
                      SettingsStore.get().setBoolean(PREF_AUTO_CHECK_UPDATE, value);
                    }
                  })
              }
              .width('100%')
              .padding({ left: 4, right: 4, top: 10, bottom: 10 })
              .alignItems(VerticalAlign.Center)

              Row({ space: 12 }) {
                this.leadingTile($r('app.media.ic_update_channel'))
                Column({ space: 8 }) {
                  Text(Strings.t(K.updateChannel))
                    .fontSize(this.theme.scaled(16))
                    .fontColor(this.theme.colors.onSurface)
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
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .padding({ left: 4, right: 4, top: 10, bottom: 12 })
              .alignItems(VerticalAlign.Top)
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })

        // ---- links ----------------------------------------------------------
        Column() {
          SectionHeader({ title: Strings.t(K.more), inset: 4 })
          Card({ inset: 12 }) {
            Column() {
              ForEach(this.links(), (link: AboutLink) => {
                this.linkRow(link)
              }, (link: AboutLink) => link.url)
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })

        // ---- contributors ---------------------------------------------------
        Column() {
          SectionHeader({ title: Strings.t(K.otherContributors), inset: 4 })
          Card({ inset: 12 }) {
            Column() {
              ForEach(this.contributorNames(), (name: string) => {
                Row({ space: 12 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    Text(name.substring(0, 1))
                      .fontSize(this.theme.scaled(16))
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.theme.colors.onPrimaryContainer)
                      .fontFamily(this.theme.fontFamily)
                  }
                  .width(40)
                  .height(40)
                  .borderRadius(20)
                  .backgroundColor(this.theme.colors.primaryContainer)

                  Column({ space: 2 }) {
                    Text(name)
                      .fontSize(this.theme.scaled(16))
                      .fontColor(this.theme.colors.onSurface)
                      .fontFamily(this.theme.fontFamily)
                    Text(Strings.t(K.appIconDesign))
                      .fontSize(this.theme.scaled(12))
                      .fontColor(this.theme.colors.onSurfaceVariant)
                      .fontFamily(this.theme.fontFamily)
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width('100%')
                .padding({ left: 4, right: 4, top: 10, bottom: 10 })
                .alignItems(VerticalAlign.Center)
              }, (name: string) => name)
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })

        // ---- license note -----------------------------------------------------
        Text('FlClash for HarmonyOS · GPL-3.0 · upstream FlClash ' + UPSTREAM_REPO)
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.outline)
          .fontFamily(this.theme.fontFamily)
          .textAlign(TextAlign.Center)
          .width('100%')
          .padding({ top: 18, left: 16, right: 16 })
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
