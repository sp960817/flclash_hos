/**
 * User agents page (S8) — FlClash `views/config/user_agents.dart`.
 *
 *  - the list of saved user agents is a local pref (OverrideState userAgents,
 *    default ['clash-verge/v2.4.2', 'ClashforWindows/0.19.23']);
 *  - the picked one is FlClash `patchClashConfig.globalUa`: stored in
 *    OverrideState ('globalUa') and emitted as the Recipe patch entry
 *    `{op:'replace', path:'/global-ua', value:'<ua>'}` by getOverridePatch;
 *    picking "Default" clears it (core default UA).
 *  - concord `config.patch` has no globalUa field (checked: ConfigPatchParams
 *    21 fields), so nothing goes out via config.patch here.
 */
import { ThemeManager, ThemeRadius, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { OverrideState } from '../../services/state/OverrideState';
import { DEFAULT_GLOBAL_UA } from '../../services/models/ConfigModels';
import { Glyph } from '../common/Glyph';
import { AppDialog } from '../common/Dialog';
import { SettingsSection, SettingsDivider, SettingsActionRow, withAlpha } from './SettingsKit';

@Component
export struct UserAgentsPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State rev: number = 0;
  @State dialogVisible: boolean = false;
  @State draft: string = '';
  @State editTarget: string = '';
  @State deleteVisible: boolean = false;
  @State deleteTarget: string = '';
  private store: OverrideState = OverrideState.get();

  private ua(): string {
    return this.store.globalUa();
  }

  private list(): string[] {
    return this.store.userAgents();
  }

  /** Same gray capsule fill as AppDialog's other button, distinct from the panel in both modes. */
  private inputFill(): string {
    return this.theme.colors.surfaceContainer;
  }

  private openAdd(): void {
    this.editTarget = '';
    this.draft = '';
    this.dialogVisible = true;
  }

  private openEdit(ua: string): void {
    this.editTarget = ua;
    this.draft = ua;
    this.dialogVisible = true;
  }

  private commitDraft(): void {
    const value: string = this.draft.trim();
    this.dialogVisible = false;
    if (value === '') {
      return;
    }
    const cur: string[] = this.list();
    if (this.editTarget === '') {
      if (cur.indexOf(value) < 0) {
        cur.push(value);
      }
    } else {
      for (let i = 0; i < cur.length; i++) {
        if (cur[i] === this.editTarget) {
          cur[i] = value;
        }
      }
      if (this.ua() === this.editTarget) {
        this.store.setGlobalUa(value);
      }
    }
    this.store.setUserAgents(cur);
    this.rev = this.rev + 1;
  }

  private askDelete(ua: string): void {
    this.deleteTarget = ua;
    this.deleteVisible = true;
  }

  private confirmDelete(): void {
    const target: string = this.deleteTarget;
    this.deleteVisible = false;
    const next: string[] = [];
    const cur: string[] = this.list();
    for (let i = 0; i < cur.length; i++) {
      if (cur[i] !== target) {
        next.push(cur[i]);
      }
    }
    this.store.setUserAgents(next);
    if (this.ua() === target) {
      this.store.setGlobalUa('');
    }
    this.rev = this.rev + 1;
  }

  @Builder
  checkSlot(selected: boolean) {
    Stack({ alignContent: Alignment.Center }) {
      if (selected) {
        Glyph({ icon: $r('app.media.ic_check'), iconSize: 20, tint: this.theme.colors.primary })
      }
    }
    .width(24)
    .height(24)
  }

  @Builder
  defaultRow() {
    Row({ space: 8 }) {
      Row({ space: 8 }) {
        this.checkSlot(this.ua() === '')
        Column({ space: 2 }) {
          Text(Strings.t(K.defaultText))
            .fontSize(this.theme.scaled(17))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(22))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(DEFAULT_GLOBAL_UA)
            .fontSize(this.theme.scaled(15))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(20))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.store.setGlobalUa('');
        this.rev = this.rev + 1;
      })
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  itemRow(item: string) {
    Row({ space: 4 }) {
      Row({ space: 8 }) {
        this.checkSlot(this.ua() === item)
        Text(item)
          .fontSize(this.theme.scaled(17))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(22))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.store.setGlobalUa(item);
        this.rev = this.rev + 1;
      })

      Row() {
        Glyph({ icon: $r('app.media.ic_edit'), iconSize: 20, tint: this.theme.colors.onSurfaceVariant })
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .borderRadius(18)
      .onClick(() => {
        this.openEdit(item);
      })

      Row() {
        Glyph({ icon: $r('app.media.ic_delete'), iconSize: 20, tint: this.theme.colors.error })
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .borderRadius(18)
      .onClick(() => {
        this.askDelete(item);
      })
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 16, right: 8, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Scroll() {
        Column() {
          SettingsSection({
            title: Strings.t(K.userAgent),
            footer: 'Recipe patch: /global-ua (FlClash patchClashConfig.globalUa) · config.patch has no globalUa field'
          }) {
            Column() {
              this.defaultRow()
              ForEach(this.list(), (item: string) => {
                SettingsDivider()
                this.itemRow(item)
              }, (item: string) => item + ':' + (this.ua() === item ? '1' : '0'))
              SettingsDivider()
              SettingsActionRow({
                title: Strings.t(K.add),
                icon: $r('app.media.ic_add'),
                onTap: () => {
                  this.openAdd();
                }
              })
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 2, bottom: 28 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      AppDialog({
        show: $dialogVisible,
        title: this.editTarget === '' ? Strings.t(K.add) : Strings.t(K.edit),
        confirmText: Strings.t(K.save),
        cancelText: Strings.t(K.cancel),
        onConfirm: () => {
          this.commitDraft();
        }
      }) {
        TextInput({ text: this.draft, placeholder: Strings.t(K.userAgent) })
          .fontSize(this.theme.scaled(17))
          .fontColor(this.theme.colors.onSurface)
          .placeholderColor(withAlpha(this.theme.colors.onSurfaceVariant, 0.6))
          .backgroundColor(this.inputFill())
          .borderRadius(ThemeRadius.MD)
          .width('100%')
          .onChange((v: string) => {
            this.draft = v;
          })
      }

      AppDialog({
        show: $deleteVisible,
        title: Strings.t(K.delete),
        message: this.deleteTarget,
        confirmText: Strings.t(K.delete),
        cancelText: Strings.t(K.cancel),
        destructive: true,
        onConfirm: () => {
          this.confirmDelete();
        }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
