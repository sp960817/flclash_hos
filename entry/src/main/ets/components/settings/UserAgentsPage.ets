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
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { OverrideState } from '../../services/state/OverrideState';
import { DEFAULT_GLOBAL_UA } from '../../services/models/ConfigModels';
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { ListRow } from '../common/ListRow';
import { Glyph } from '../common/Glyph';
import { ActionButton } from '../common/ActionButton';
import { AppDialog } from '../common/Dialog';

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
  selectedMark(on: boolean) {
    if (on) {
      Glyph({ icon: $r('app.media.ic_check'), iconSize: 20, tint: this.theme.colors.primary })
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Scroll() {
        Column({ space: 4 }) {
          SectionHeader({
            title: Strings.t(K.userAgent),
            caption: 'Recipe patch: /global-ua (FlClash patchClashConfig.globalUa) · config.patch has no globalUa field',
            action: Strings.t(K.add),
            onAction: () => {
              this.openAdd();
            }
          })
          Card({ inset: 8 }) {
            Column() {
              ListRow({
                title: Strings.t(K.defaultText),
                subtitle: DEFAULT_GLOBAL_UA,
                value: this.ua() === '' ? '✓' : '',
                showChevron: false,
                onTap: () => {
                  this.store.setGlobalUa('');
                  this.rev = this.rev + 1;
                }
              })
              ForEach(this.list(), (item: string) => {
                Column() {
                  Row({ space: 6 }) {
                    Column() {
                      ListRow({
                        title: item,
                        value: this.ua() === item ? '✓' : '',
                        showChevron: false,
                        compact: true,
                        onTap: () => {
                          this.store.setGlobalUa(item);
                          this.rev = this.rev + 1;
                        }
                      })
                    }
                    .layoutWeight(1)

                    Row() {
                      Glyph({ icon: $r('app.media.ic_edit'), iconSize: 18, tint: this.theme.colors.onSurfaceVariant })
                    }
                    .width(36)
                    .height(36)
                    .justifyContent(FlexAlign.Center)
                    .borderRadius(18)
                    .onClick(() => {
                      this.openEdit(item);
                    })
                    Row() {
                      Glyph({ icon: $r('app.media.ic_delete'), iconSize: 18, tint: this.theme.colors.error })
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
                  .alignItems(VerticalAlign.Center)
                }
                .width('100%')
              }, (item: string) => item + ':' + (this.ua() === item ? '1' : '0'))
            }
            .width('100%')
          }
          Row() {
            ActionButton({
              label: Strings.t(K.add),
              variant: 'tonal',
              onTap: () => {
                this.openAdd();
              }
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 8, bottom: 12 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 6, bottom: 28 })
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
          .fontSize(this.theme.scaled(15))
          .fontColor(this.theme.colors.onSurface)
          .placeholderColor(this.theme.colors.outline)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .borderRadius(12)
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
