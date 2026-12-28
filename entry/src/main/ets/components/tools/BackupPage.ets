/**
 * Backup & restore page (FlClash `views/backup_and_restore.dart`).
 *
 *  - Local: zip archive via @ohos.zlib, saved / picked with
 *    @ohos.file.picker DocumentViewPicker.
 *  - Remote: WebDAV (OPTIONS / MKCOL / PUT / GET) via services/BackupApi.ets
 *    DavClient (@ohos.net.http, HTTP basic auth). Fields: url, username,
 *    password, file name; stored in SettingsStore pref `dav.config`.
 *  - Restore always asks: profiles only (restoreOnlyConfig) or all data
 *    (restoreAllData).
 */
import { common } from '@kit.AbilityKit';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { SettingsStore } from '../../services/SettingsStore';
import { BackupApi } from '../../services/BackupApi';
import {
  DavConfig,
  DEFAULT_DAV_FILE,
  OpResult,
  PREF_DAV_CONFIG,
  RestoreOption
} from '../../services/models/ToolsModels';
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { ListRow } from '../common/ListRow';
import { FormRow } from '../common/FormRow';
import { ActionButton } from '../common/ActionButton';
import { LoadingRow } from '../common/LoadingRow';

@Component
export struct BackupPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State dav: DavConfig = new DavConfig();
  @State hasDav: boolean = false;
  @State editing: boolean = false;
  @State editUrl: string = '';
  @State editUser: string = '';
  @State editPassword: string = '';
  @State fileName: string = DEFAULT_DAV_FILE;
  @State davState: string = 'idle'; // idle | checking | ok | fail
  @State busy: boolean = false;
  @State busyLabel: string = '';
  @State message: string = '';
  @State messageError: boolean = false;
  @State askRestore: boolean = false;
  @State askForDav: boolean = false;
  private filesDir: string = '';

  aboutToAppear(): void {
    const ctx: common.Context | undefined = this.hostContext();
    if (ctx !== undefined) {
      this.filesDir = ctx.filesDir;
      SettingsStore.get().init(ctx.filesDir);
    }
    this.loadDav();
  }

  private hostContext(): common.Context | undefined {
    try {
      return this.getUIContext().getHostContext();
    } catch (err) {
      return undefined;
    }
  }

  private loadDav(): void {
    const raw: string = SettingsStore.get().getString(PREF_DAV_CONFIG, '');
    if (raw === '') {
      this.hasDav = false;
      this.dav = new DavConfig();
      return;
    }
    try {
      const parsed = JSON.parse(raw) as DavConfig;
      const cfg: DavConfig = new DavConfig();
      cfg.url = parsed.url !== undefined ? parsed.url : '';
      cfg.username = parsed.username !== undefined ? parsed.username : '';
      cfg.password = parsed.password !== undefined ? parsed.password : '';
      cfg.fileName = parsed.fileName !== undefined && parsed.fileName !== '' ? parsed.fileName : DEFAULT_DAV_FILE;
      this.dav = cfg;
      this.fileName = cfg.fileName;
      this.hasDav = cfg.url !== '';
      if (this.hasDav) {
        this.ping();
      }
    } catch (err) {
      this.hasDav = false;
      this.dav = new DavConfig();
    }
  }

  private saveDav(cfg: DavConfig): void {
    this.dav = cfg;
    this.fileName = cfg.fileName;
    this.hasDav = true;
    SettingsStore.get().setString(PREF_DAV_CONFIG, JSON.stringify(cfg));
  }

  private removeDav(): void {
    SettingsStore.get().remove(PREF_DAV_CONFIG);
    this.dav = new DavConfig();
    this.hasDav = false;
    this.editing = false;
    this.davState = 'idle';
  }

  private async ping(): Promise<void> {
    if (!this.dav.isValid()) {
      this.davState = 'fail';
      return;
    }
    this.davState = 'checking';
    const res: OpResult = await BackupApi.webdavPing(this.dav);
    this.davState = res.ok ? 'ok' : 'fail';
  }

  private openForm(): void {
    this.editUrl = this.dav.url;
    this.editUser = this.dav.username;
    this.editPassword = this.dav.password;
    this.editing = true;
  }

  private submitForm(): void {
    const cfg: DavConfig = new DavConfig();
    cfg.url = this.editUrl.trim();
    cfg.username = this.editUser.trim();
    cfg.password = this.editPassword;
    cfg.fileName = this.fileName.trim() !== '' ? this.fileName.trim() : DEFAULT_DAV_FILE;
    if (!cfg.isValid()) {
      this.setMessage(Strings.t(K.addressTip), true);
      return;
    }
    this.saveDav(cfg);
    this.editing = false;
    this.setMessage('', false);
    this.ping();
  }

  private setMessage(text: string, error: boolean): void {
    this.message = text;
    this.messageError = error;
  }

  private finish(res: OpResult, successText: string): void {
    this.busy = false;
    if (res.ok) {
      this.setMessage(successText, false);
    } else if (res.message === 'cancelled') {
      this.setMessage('', false);
    } else {
      this.setMessage(res.message, true);
    }
  }

  private async backupLocal(): Promise<void> {
    const ctx: common.Context | undefined = this.hostContext();
    if (ctx === undefined) {
      return;
    }
    this.busy = true;
    this.busyLabel = Strings.t(K.backup);
    const res: OpResult = await BackupApi.exportLocal(ctx, this.filesDir);
    this.finish(res, Strings.t(K.backupSuccess));
  }

  private async backupDav(): Promise<void> {
    this.busy = true;
    this.busyLabel = Strings.t(K.backup);
    const res: OpResult = await BackupApi.webdavBackup(this.filesDir, this.dav);
    this.finish(res, Strings.t(K.backupSuccess));
  }

  private askRestoreTarget(forDav: boolean): void {
    this.askForDav = forDav;
    this.askRestore = true;
  }

  private pickRestoreOption(option: RestoreOption): void {
    this.askRestore = false;
    this.runRestore(option);
  }

  private async runRestore(option: RestoreOption): Promise<void> {
    this.busy = true;
    this.busyLabel = Strings.t(K.restore);
    let res: OpResult;
    if (this.askForDav) {
      res = await BackupApi.webdavRestore(this.filesDir, this.dav, option);
    } else {
      const ctx: common.Context | undefined = this.hostContext();
      if (ctx === undefined) {
        this.busy = false;
        return;
      }
      res = await BackupApi.importLocal(ctx, this.filesDir, option);
    }
    this.finish(res, Strings.t(K.restoreSuccess));
  }

  private changeFileName(value: string): void {
    this.fileName = value;
    if (this.hasDav) {
      const next: DavConfig = this.dav.clone();
      next.fileName = value.trim() !== '' ? value.trim() : DEFAULT_DAV_FILE;
      this.dav = next;
      SettingsStore.get().setString(PREF_DAV_CONFIG, JSON.stringify(next));
    }
  }

  private davColor(): string {
    if (this.davState === 'ok') {
      return this.theme.colors.success;
    }
    if (this.davState === 'fail') {
      return this.theme.colors.error;
    }
    return this.theme.colors.outline;
  }

  private davStatusText(): string {
    if (this.davState === 'checking') {
      return Strings.t(K.connectivity) + ': ' + Strings.t(K.loading);
    }
    if (this.davState === 'ok') {
      return Strings.t(K.connectivity) + ': OK';
    }
    if (this.davState === 'fail') {
      return Strings.t(K.connectivity) + ': ' + Strings.t(K.updateFailed);
    }
    return Strings.t(K.connectivity);
  }

  @Builder
  restoreDialog() {
    if (this.askRestore) {
      Column() {
        Column({ space: 4 }) {
          Text(Strings.t(K.restore))
            .fontSize(this.theme.scaled(18))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          ListRow({
            title: Strings.t(K.restoreOnlyConfig),
            showChevron: false,
            onTap: () => {
              this.pickRestoreOption('profiles');
            }
          })
          ListRow({
            title: Strings.t(K.restoreAllData),
            showChevron: false,
            onTap: () => {
              this.pickRestoreOption('all');
            }
          })
          ListRow({
            title: Strings.t(K.cancel),
            showChevron: false,
            onTap: () => {
              this.askRestore = false;
            }
          })
        }
        .width('84%')
        .constraintSize({ maxWidth: 380 })
        .padding(14)
        .borderRadius(24)
        .backgroundColor(this.theme.colors.surfaceContainerHigh)
        .onClick(() => {
          // swallow scrim clicks
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor(this.theme.colors.scrim)
      .onClick(() => {
        this.askRestore = false;
      })
    }
  }

  @Builder
  davForm() {
    Card({ inset: 14 }) {
      Column({ space: 2 }) {
        FormRow({
          label: Strings.t(K.address),
          text: this.editUrl,
          placeholder: 'https://dav.example.com/dav',
          onTextChange: (v: string) => {
            this.editUrl = v;
          }
        })
        FormRow({
          label: Strings.t(K.account),
          text: this.editUser,
          placeholder: Strings.t(K.required),
          onTextChange: (v: string) => {
            this.editUser = v;
          }
        })
        FormRow({
          label: Strings.t(K.password),
          text: this.editPassword,
          placeholder: Strings.t(K.required),
          masked: true,
          onTextChange: (v: string) => {
            this.editPassword = v;
          }
        })
        Row({ space: 8 }) {
          if (this.hasDav) {
            ActionButton({
              label: Strings.t(K.delete),
              variant: 'destructive',
              onTap: () => {
                this.removeDav();
              }
            })
          }
          Blank()
          ActionButton({
            label: Strings.t(K.cancel),
            variant: 'text',
            onTap: () => {
              this.editing = false;
            }
          })
          ActionButton({
            label: Strings.t(K.save),
            variant: 'filled',
            isEnabled: this.editUrl.trim() !== '' && this.editUser.trim() !== '' && this.editPassword !== '',
            onTap: () => {
              this.submitForm();
            }
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ top: 6 })
      }
      .width('100%')
    }
  }

  build() {
    Stack() {
      Scroll() {
        Column() {
          if (this.busy) {
            LoadingRow({ label: this.busyLabel })
          }
          if (this.message !== '') {
            Column() {
              Card({ inset: 12, fill: 'container' }) {
                Text(this.message)
                  .fontSize(this.theme.scaled(13))
                  .fontColor(this.messageError ? this.theme.colors.error : this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .width('100%')
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 8 })
          }

          // ---- Remote (WebDAV) -------------------------------------------
          SectionHeader({ title: Strings.t(K.remote), inset: 18 })
          Column() {
            if (this.editing || !this.hasDav) {
              this.davForm()
            } else {
              Card({ inset: 12 }) {
                Column() {
                  Row({ space: 12 }) {
                    Column({ space: 3 }) {
                      Text(this.dav.username)
                        .fontSize(this.theme.scaled(15))
                        .fontColor(this.theme.colors.onSurface)
                        .fontFamily(this.theme.fontFamily)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.dav.url)
                        .fontSize(this.theme.scaled(12))
                        .fontColor(this.theme.colors.onSurfaceVariant)
                        .fontFamily(this.theme.fontFamily)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Row({ space: 6 }) {
                        Text(this.davStatusText())
                          .fontSize(this.theme.scaled(12))
                          .fontColor(this.davState === 'ok' ? this.theme.colors.success
                            : (this.davState === 'fail' ? this.theme.colors.error : this.theme.colors.onSurfaceVariant))
                          .fontFamily(this.theme.fontFamily)
                        Circle()
                          .width(10)
                          .height(10)
                          .fill(this.davColor())
                      }
                      .alignItems(VerticalAlign.Center)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    ActionButton({
                      label: Strings.t(K.edit),
                      variant: 'text',
                      onTap: () => {
                        this.openForm();
                      }
                    })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  FormRow({
                    label: Strings.t(K.file),
                    text: this.fileName,
                    placeholder: DEFAULT_DAV_FILE,
                    onTextChange: (v: string) => {
                      this.changeFileName(v);
                    }
                  })
                  Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
                  ListRow({
                    title: Strings.t(K.backup),
                    showChevron: false,
                    disabled: this.busy,
                    onTap: () => {
                      this.backupDav();
                    }
                  })
                  ListRow({
                    title: Strings.t(K.restore),
                    showChevron: false,
                    disabled: this.busy,
                    onTap: () => {
                      this.askRestoreTarget(true);
                    }
                  })
                }
                .width('100%')
              }
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16 })

          // ---- Local ------------------------------------------------------
          SectionHeader({ title: Strings.t(K.local), inset: 18 })
          Column() {
            Card({ inset: 12 }) {
              Column() {
                ListRow({
                  title: Strings.t(K.backup),
                  icon: $r('app.media.ic_tools_backup'),
                  disabled: this.busy,
                  onTap: () => {
                    this.backupLocal();
                  }
                })
                ListRow({
                  title: Strings.t(K.restore),
                  icon: $r('app.media.ic_reset'),
                  disabled: this.busy,
                  onTap: () => {
                    this.askRestoreTarget(false);
                  }
                })
              }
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

      this.restoreDialog()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
