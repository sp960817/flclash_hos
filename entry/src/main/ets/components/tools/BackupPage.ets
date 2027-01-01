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
import { BackupApi, DavClient } from '../../services/BackupApi';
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
import { Glyph } from '../common/Glyph';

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
  @State archives: string[] = [];
  @State showHistory: boolean = false;
  private archive: string = '';

  private async listArchives(): Promise<void> {
    this.busy = true;
    this.busyLabel = 'WebDAV';
    try {
      this.archives = await new DavClient(this.dav).archives();
      this.showHistory = true;
    } catch (err) {
      this.getUIContext().showAlertDialog({ message: String(err) });
    } finally {
      this.busy = false;
    }
  }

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
      const target = this.dav.clone();
      target.fileName = this.archive;
      res = await BackupApi.webdavRestore(this.filesDir, target, option);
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

  @Builder
  connectionIndicator() {
    if (this.davState === 'checking') {
      LoadingProgress()
        .width(12)
        .height(12)
        .color(this.theme.colors.primary)
    } else {
      Circle()
        .width(12)
        .height(12)
        .fill(this.davColor())
    }
  }

  @Builder
  restoreDialog() {
    if (this.askRestore) {
      Column() {
        Column({ space: 4 }) {
          Text(Strings.t(K.restore))
            .fontSize(this.theme.scaled(19))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 16, right: 16, top: 12, bottom: 8 })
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
        .padding({ left: 8, right: 8, top: 8, bottom: 10 })
        .borderRadius(26)
        .backgroundColor(this.theme.colors.surfaceContainerHigh)
        .shadow({ radius: 28, color: '#40000000', offsetY: 6 })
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
    Card({ inset: 12 }) {
      Column({ space: 2 }) {
        Text(Strings.t(K.webDAVConfiguration))
          .fontSize(this.theme.scaled(16))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ left: 4, right: 4, top: 4, bottom: 4 })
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
        Row({ space: 4 }) {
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
        .margin({ top: 8 })
      }
      .width('100%')
    }
  }

  @Builder
  davBindRow() {
    Card({ inset: 12 }) {
      Row({ space: 12 }) {
        Glyph({ icon: $r('app.media.ic_account'), iconSize: 22, tint: this.theme.colors.onSurfaceVariant })
        Column({ space: 2 }) {
          Text(Strings.t(K.noInfo))
            .fontSize(this.theme.scaled(16))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
          Text(Strings.t(K.pleaseBindWebDAV))
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        ActionButton({
          label: Strings.t(K.bindKey),
          variant: 'tonal',
          onTap: () => {
            this.openForm();
          }
        })
      }
      .width('100%')
      .padding({ left: 4, right: 4, top: 4, bottom: 4 })
      .alignItems(VerticalAlign.Center)
    }
  }

  @Builder
  davAccountCard() {
    Card({ inset: 12 }) {
      Column() {
        Row({ space: 12 }) {
          Glyph({ icon: $r('app.media.ic_account'), iconSize: 22, tint: this.theme.colors.onSurfaceVariant })
          Column({ space: 4 }) {
            Text(this.dav.username)
              .fontSize(this.theme.scaled(16))
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row({ space: 6 }) {
              Text(Strings.t(K.connectivity))
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
              this.connectionIndicator()
            }
            .alignItems(VerticalAlign.Center)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          ActionButton({
            label: Strings.t(K.edit),
            variant: 'tonal',
            onTap: () => {
              this.openForm();
            }
          })
        }
        .width('100%')
        .padding({ left: 4, right: 4, top: 6, bottom: 6 })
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
            this.listArchives();
          }
        })
      }
      .width('100%')
    }
  }

  build() {
    Stack() {
      if (this.showHistory) {
        Column() {
          Button('‹ WebDAV').onClick(() => { this.showHistory = false; })
          if (this.archives.length === 0) {
            Text(Strings.current() === 'zh' ? '没有备份' : 'No backups').fontColor(this.theme.colors.onSurface)
          }
          List() {
            ForEach(this.archives, (file: string) => {
              ListItem() {
                ListRow({
                  title: file,
                  onTap: () => {
                    this.archive = file;
                    this.askRestoreTarget(true);
                  }
                })
              }
            }, (file: string) => file)
          }.layoutWeight(1)
        }.padding(16).height('100%').width('100%')
      } else {
      Scroll() {
        Column() {
          if (this.busy) {
            LoadingRow({ label: this.busyLabel })
          }
          if (this.message !== '') {
            Column() {
              Card({ inset: 12, fill: 'container', cornerRadius: 16 }) {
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
          Column() {
            SectionHeader({ title: Strings.t(K.remote), inset: 4 })
            if (this.editing) {
              this.davForm()
            } else if (!this.hasDav) {
              this.davBindRow()
            } else {
              this.davAccountCard()
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16 })

          // ---- Local ------------------------------------------------------
          Column() {
            SectionHeader({ title: Strings.t(K.local), inset: 4 })
            Card({ inset: 12 }) {
              Column() {
                ListRow({
                  title: Strings.t(K.backup),
                  showChevron: false,
                  disabled: this.busy,
                  onTap: () => {
                    this.backupLocal();
                  }
                })
                ListRow({
                  title: Strings.t(K.restore),
                  showChevron: false,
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
        .padding({ top: 4, bottom: 28 })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      }
      this.restoreDialog()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
