/**
 * Icon sets page (T4 — FlClash v0.9.7 `views/config/icon_sets.dart`):
 * add an icon gallery (`{name, icons:[{name, url}]}`, Quantumult X / Loon
 * format) from a URL, pasted JSON or a picked file; list / rename / sync /
 * delete.
 *
 * Honesty note: the concord core has no icon-set concept (its config schema
 * only has a per-group `icon` string, and FlClash itself keeps icon sets in
 * its app database for the UI, not in the profile). So these are stored on
 * device in `profiles_meta.json` (`iconSets`) and are NOT injected into the
 * recipe.
 */
import { common } from '@kit.AbilityKit';
import { AppStore } from '../../services/AppStore';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { IconSet, IconSetIcon, formatDateTime } from '../../services/models/ProfileModels';
import { ProfilesState } from '../../services/state/ProfilesState';
import { PickedFile, pickAnyTextFile } from '../../services/ProfileApi';
import { Card } from '../common/Card';
import { ActionButton } from '../common/ActionButton';
import { EmptyState } from '../common/EmptyState';
import { FormRow } from '../common/FormRow';
import { SectionHeader } from '../common/SectionHeader';
import { Glyph } from '../common/Glyph';
import { PROFILE_CARD_RADIUS, PROFILE_INPUT_RADIUS } from './ProfileTheme';

const ICON_PREVIEW_LIMIT: number = 8;

@Component
export struct IconSetsPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State sets: IconSet[] = [];
  @State mode: string = '';
  @State urlInput: string = '';
  @State nameInput: string = '';
  @State pasteInput: string = '';
  @State renameInput: string = '';
  @State expandedId: string = '';
  @State status: string = '';
  @State busy: boolean = false;
  private store: AppStore = AppStore.get();
  private state: ProfilesState = ProfilesState.ensure();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.state = ProfilesState.ensure();
    this.unsub = this.store.subscribe(() => {
      this.sync();
    });
    this.sync();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private sync(): void {
    this.sets = this.state.iconSets.slice();
  }

  private hostContext(): common.Context | undefined {
    return this.getUIContext().getHostContext();
  }

  private async addFromUrl(): Promise<void> {
    if (this.busy) {
      return;
    }
    const url: string = this.urlInput.trim();
    if (url === '') {
      this.status = Strings.t(K.emptyTip, [Strings.t(K.url)]);
      return;
    }
    this.busy = true;
    this.status = Strings.t(K.importUrl) + '…';
    try {
      const id: string = await this.state.importIconSetFromUrl(url, this.nameInput);
      if (id === '') {
        this.status = this.state.message !== '' ? this.state.message : Strings.t(K.invalidIconSet);
        return;
      }
      this.urlInput = '';
      this.nameInput = '';
      this.mode = '';
      this.status = '';
      this.sync();
    } finally {
      this.busy = false;
    }
  }

  private addFromContent(name: string, content: string): void {
    const id: string = this.state.addIconSet(name, content, '');
    if (id === '') {
      this.status = Strings.t(K.invalidIconSet);
      return;
    }
    this.pasteInput = '';
    this.nameInput = '';
    this.mode = '';
    this.status = '';
    this.sync();
  }

  private async addFromFile(): Promise<void> {
    const ctx: common.Context | undefined = this.hostContext();
    if (ctx === undefined) {
      return;
    }
    const picked: PickedFile | null = await pickAnyTextFile(ctx, ['Icon sets|.json,.txt']);
    if (picked === null) {
      return;
    }
    const base: string = picked.name.replace(new RegExp('\\.[A-Za-z0-9]+$'), '');
    this.addFromContent(base !== '' ? base : '', picked.content);
  }

  private async syncSet(set: IconSet): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.status = set.name + ': ' + Strings.t(K.sync) + '…';
    try {
      const ok: boolean = await this.state.syncIconSet(set.id);
      this.status = ok ? (set.name + ': ' + Strings.t(K.sync) + ' OK')
        : (this.state.message !== '' ? this.state.message : Strings.t(K.updateFailed));
      this.sync();
    } finally {
      this.busy = false;
    }
  }

  private iconSummary(set: IconSet): string {
    const parts: string[] = [];
    const limit: number = set.icons.length < ICON_PREVIEW_LIMIT ? set.icons.length : ICON_PREVIEW_LIMIT;
    for (let i = 0; i < limit; i++) {
      const icon: IconSetIcon = set.icons[i];
      parts.push(icon.name);
    }
    let text: string = parts.join(', ');
    if (set.icons.length > limit) {
      text += ' +' + (set.icons.length - limit).toString();
    }
    return text;
  }

  @Builder
  addPanel() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        ActionButton({
          label: Strings.t(K.importUrl),
          variant: this.mode === 'url' ? 'filled' : 'tonal',
          isEnabled: !this.busy,
          onTap: () => {
            this.mode = this.mode === 'url' ? '' : 'url';
            this.status = '';
          }
        })
        ActionButton({
          label: Strings.t(K.paste),
          variant: this.mode === 'paste' ? 'filled' : 'tonal',
          isEnabled: !this.busy,
          onTap: () => {
            this.mode = this.mode === 'paste' ? '' : 'paste';
            this.status = '';
          }
        })
      }
      .width('100%')
      Row({ space: 8 }) {
        ActionButton({
          label: Strings.t(K.importFile),
          variant: 'tonal',
          isEnabled: !this.busy,
          onTap: () => {
            this.addFromFile();
          }
        })
      }
      .width('100%')

      if (this.mode === 'url' || this.mode === 'paste') {
        Card({ inset: 8, cornerRadius: PROFILE_CARD_RADIUS, fill: 'container' }) {
          Column({ space: 6 }) {
            if (this.mode === 'url') {
              FormRow({
                label: Strings.t(K.url),
                text: this.urlInput,
                placeholder: 'https://…/icons.json',
                onTextChange: (value: string) => {
                  this.urlInput = value;
                }
              })
            }
            FormRow({
              label: Strings.t(K.nameKey),
              text: this.nameInput,
              placeholder: Strings.t(K.options),
              onTextChange: (value: string) => {
                this.nameInput = value;
              }
            })
            if (this.mode === 'paste') {
              TextArea({ text: this.pasteInput, placeholder: '{"name":"…","icons":[{"name":"…","url":"https://…"}]}' })
                .height(120)
                .margin({ left: 4, right: 4 })
                .fontSize(this.theme.scaled(12))
                .fontFamily('monospace')
                .fontColor(this.theme.colors.onSurface)
                .placeholderColor(this.theme.colors.outline)
                .backgroundColor(this.theme.colors.surface)
                .borderRadius(PROFILE_INPUT_RADIUS)
                .padding(10)
                .onChange((value: string) => {
                  this.pasteInput = value;
                })
            }
            Row() {
              if (this.mode === 'url') {
                ActionButton({
                  label: this.busy ? Strings.t(K.updatingProfiles) : Strings.t(K.add),
                  variant: 'filled',
                  isEnabled: !this.busy,
                  onTap: () => {
                    this.addFromUrl();
                  }
                })
              } else {
                ActionButton({
                  label: Strings.t(K.save),
                  variant: 'filled',
                  isEnabled: !this.busy && this.pasteInput.trim() !== '',
                  onTap: () => {
                    this.addFromContent(this.nameInput, this.pasteInput);
                  }
                })
              }
            }
            .width('100%')
            .justifyContent(FlexAlign.End)
            .padding({ left: 4, right: 4, top: 4, bottom: 4 })
          }
          .width('100%')
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  setRow(set: IconSet, index: number) {
    Column() {
      if (index > 0) {
        Divider()
          .color(this.theme.colors.outlineVariant)
          .strokeWidth(0.5)
          .opacity(0.6)
          .margin({ left: 12, right: 12 })
      }
      Column({ space: 8 }) {
        Row({ space: 12 }) {
          Row() {
            Glyph({ icon: $r('app.media.ic_theme'), iconSize: 20, tint: this.theme.colors.primary })
          }
          .width(36)
          .height(36)
          .borderRadius(12)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(this.theme.colors.primaryContainer)

          Column({ space: 2 }) {
            Row({ space: 8 }) {
              Text(set.name)
                .fontSize(this.theme.scaled(16))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(set.icons.length.toString())
                .fontSize(this.theme.scaled(11))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.primary)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                .borderRadius(10)
                .backgroundColor(this.theme.colors.primaryContainer)
            }
            Text((set.isRemote() ? Strings.t(K.remote) : Strings.t(K.local))
              + (set.lastUpdateMs > 0 ? ' · ' + formatDateTime(set.lastUpdateMs) : ''))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Image($r('app.media.ic_chevron_right'))
            .width(20)
            .height(20)
            .fillColor(this.theme.colors.outline)
            .objectFit(ImageFit.Contain)
            .rotate({ angle: this.expandedId === set.id ? 90 : 0 })
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 12, bottom: 12 })
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          if (this.expandedId === set.id) {
            this.expandedId = '';
          } else {
            this.expandedId = set.id;
            this.renameInput = set.name;
          }
        })

        if (this.expandedId === set.id) {
          Column({ space: 8 }) {
            Text(this.iconSummary(set))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
            FormRow({
              label: Strings.t(K.nameKey),
              text: this.renameInput,
              placeholder: set.name,
              onTextChange: (value: string) => {
                this.renameInput = value;
              }
            })
            Row({ space: 8 }) {
              ActionButton({
                label: Strings.t(K.rename),
                variant: 'tonal',
                isEnabled: this.renameInput.trim() !== '',
                onTap: () => {
                  this.state.renameIconSet(set.id, this.renameInput);
                  this.status = '';
                  this.sync();
                }
              })
              if (set.isRemote()) {
                ActionButton({
                  label: Strings.t(K.sync),
                  variant: 'tonal',
                  isEnabled: !this.busy,
                  onTap: () => {
                    this.syncSet(set);
                  }
                })
              }
            }
            .width('100%')
            Row({ space: 8 }) {
              ActionButton({
                label: Strings.t(K.delete),
                variant: 'text',
                isEnabled: !this.busy,
                onTap: () => {
                  this.state.removeIconSet(set.id);
                  if (this.expandedId === set.id) {
                    this.expandedId = '';
                  }
                  this.sync();
                }
              })
            }
            .width('100%')
            .justifyContent(FlexAlign.Start)
          }
          .width('100%')
          .padding({ left: 10, right: 10, bottom: 12 })
          .alignItems(HorizontalAlign.Start)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        SectionHeader({ title: Strings.t(K.iconSets), inset: 4 })
        Text('Icon sets are kept on this device for the UI gallery (FlClash stores them in its local database too). '
          + 'They are not part of the core config.')
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ left: 4, right: 4 })
        this.addPanel()
        if (this.status !== '') {
          Text(this.status)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .borderRadius(14)
            .backgroundColor(this.theme.colors.surfaceContainer)
        }
        if (this.sets.length === 0) {
          EmptyState({
            title: Strings.t(K.iconSetsEmptyTip),
            description: Strings.t(K.iconSets),
            icon: $r('app.media.ic_theme')
          })
        } else {
          Card({ inset: 4, cornerRadius: PROFILE_CARD_RADIUS }) {
            Column() {
              ForEach(this.sets, (set: IconSet, index: number) => {
                this.setRow(set, index)
              }, (set: IconSet, index: number) => set.id + '|' + set.name + '|' + set.icons.length.toString()
                + '|' + index.toString() + '|'
                + set.lastUpdateMs.toString() + '|' + (this.expandedId === set.id ? '1' : '0') + '|' + this.renameInput)
            }
            .width('100%')
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 32 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
    .align(Alignment.Top)
  }
}
