/**
 * "Add profile" bottom sheet — FlClash v0.9.7 `AddProfileMenu`:
 * QR code / file / link (URL or pasted content, batch links) / clipboard / custom profile.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { BottomSheet } from '../common/Sheet';
import { ListRow } from '../common/ListRow';
import { ActionButton } from '../common/ActionButton';
import { ProfilesState, ImportOutcome } from '../../services/state/ProfilesState';
import { readClipboardText } from '../../services/ProfileApi';
import { PROFILE_CARD_RADIUS, PROFILE_INPUT_RADIUS } from './ProfileTheme';

/** Actions the host view performs (need a UIAbility context). */
export const ADD_QR: string = 'qr';
export const ADD_FILE: string = 'file';
export const ADD_CUSTOM: string = 'custom';

@Component
export struct AddProfileSheet {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Link @Watch('onVisibleChange') visible: boolean;
  /** Called for qr / file / clipboard / custom; the host closes the sheet itself when done. */
  onAction: (action: string) => void = () => {
  };
  @State mode: string = 'menu';
  @State labelInput: string = '';
  @State textInput: string = '';
  @State status: string = '';
  @State importing: boolean = false;

  onVisibleChange(): void {
    if (this.visible) {
      this.mode = 'menu';
      this.status = '';
      this.importing = false;
    }
  }

  private close(): void {
    this.getUIContext().animateTo({ duration: 160, curve: Curve.EaseIn }, () => {
      this.visible = false;
    });
  }

  private async importLink(): Promise<void> {
    const text: string = this.textInput.trim();
    if (text === '') {
      this.status = Strings.t(K.emptyTip, [Strings.t(K.link)]);
      return;
    }
    this.importing = true;
    this.status = '';
    try {
      const outcome: ImportOutcome = await ProfilesState.ensure().importFromText(text, this.labelInput);
      if (outcome.ok) {
        this.labelInput = '';
        this.textInput = '';
        this.importing = false;
        this.close();
      } else {
        this.importing = false;
        this.status = outcome.message;
      }
    } catch (err) {
      this.importing = false;
      this.status = err instanceof Error ? err.message : 'import failed';
    }
  }

  /**
   * Imports the clipboard text. Only called from the PasteButton click handler:
   * the security component grants a one-time clipboard read when result is
   * SUCCESS, so no READ_PASTEBOARD ACL permission is needed.
   */
  private async pasteFromClipboard(result: PasteButtonOnClickResult): Promise<void> {
    if (result !== PasteButtonOnClickResult.SUCCESS) {
      this.status = 'Clipboard access denied';
      return;
    }
    this.importing = true;
    this.status = '';
    try {
      const text: string = await readClipboardText();
      if (text.trim() === '') {
        this.importing = false;
        this.status = 'Clipboard is empty';
        return;
      }
      const outcome: ImportOutcome = await ProfilesState.ensure().importFromText(text, '');
      if (outcome.ok) {
        this.importing = false;
        this.close();
      } else {
        this.importing = false;
        this.status = outcome.message;
      }
    } catch (err) {
      this.importing = false;
      this.status = err instanceof Error ? err.message : 'import failed';
    }
  }

  @Builder
  menuRow(divider: boolean, title: string, icon: Resource, onTap: () => void) {
    Column() {
      if (divider) {
        Divider()
          .color(this.theme.colors.outlineVariant)
          .strokeWidth(0.5)
          .opacity(0.6)
      }
      ListRow({
        title: title,
        icon: icon,
        onTap: onTap
      })
    }
    .width('100%')
  }

  @Builder
  menu() {
    Column() {
      this.menuRow(false, Strings.t(K.qrcode), $r('app.media.ic_search'), () => {
        this.close();
        this.onAction(ADD_QR);
      })
      this.menuRow(true, Strings.t(K.file), $r('app.media.ic_resources'), () => {
        this.close();
        this.onAction(ADD_FILE);
      })
      this.menuRow(true, Strings.t(K.link), $r('app.media.ic_language'), () => {
        this.mode = 'link';
        this.status = '';
      })
      this.menuRow(true, Strings.t(K.paste), $r('app.media.ic_logs'), () => {
        this.mode = 'paste';
        this.status = '';
      })
      this.menuRow(true, Strings.t(K.customProfile), $r('app.media.ic_add'), () => {
        this.close();
        this.onAction(ADD_CUSTOM);
      })
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 2, bottom: 2 })
  }

  @Builder
  statusText() {
    if (this.status !== '') {
      Text(this.status)
        .fontSize(this.theme.scaled(12))
        .fontColor(this.theme.colors.error)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .borderRadius(12)
        .backgroundColor(this.theme.colors.surfaceContainer)
    }
  }

  @Builder
  linkForm() {
    Column({ space: 12 }) {
      Text(Strings.t(K.link))
        .fontSize(this.theme.scaled(13))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
      TextInput({ text: this.labelInput, placeholder: Strings.t(K.label) })
        .height(46)
        .fontSize(this.theme.scaled(14))
        .fontColor(this.theme.colors.onSurface)
        .placeholderColor(this.theme.colors.outline)
        .backgroundColor(this.theme.colors.surfaceContainer)
        .borderRadius(PROFILE_INPUT_RADIUS)
        .padding({ left: 14, right: 14 })
        .onChange((value: string) => {
          this.labelInput = value;
        })
      TextArea({ text: this.textInput, placeholder: Strings.t(K.importFromLink) + ' / ' + Strings.t(K.batchLinkInputTip) })
        .height(128)
        .fontSize(this.theme.scaled(13))
        .fontColor(this.theme.colors.onSurface)
        .placeholderColor(this.theme.colors.outline)
        .backgroundColor(this.theme.colors.surfaceContainer)
        .borderRadius(PROFILE_INPUT_RADIUS)
        .padding(12)
        .onChange((value: string) => {
          this.textInput = value;
        })
      this.statusText()
      Row({ space: 10 }) {
        ActionButton({
          label: Strings.t(K.cancel),
          variant: 'text',
          onTap: () => {
            this.mode = 'menu';
            this.status = '';
          }
        })
        ActionButton({
          label: this.importing ? Strings.t(K.updatingProfiles) : Strings.t(K.import),
          variant: 'filled',
          isEnabled: !this.importing,
          onTap: () => {
            this.importLink();
          }
        })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
    }
    .width('100%')
    .padding({ top: 4 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  pasteForm() {
    Column({ space: 12 }) {
      Text(Strings.t(K.clipboardImport))
        .fontSize(this.theme.scaled(14))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding(14)
        .borderRadius(PROFILE_CARD_RADIUS)
        .backgroundColor(this.theme.colors.surfaceContainer)
      // Security component: tapping it grants a one-time clipboard read (no ACL permission).
      PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE, buttonType: ButtonType.Capsule })
        .fontSize(this.theme.scaled(15))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onPrimary)
        .backgroundColor(this.theme.colors.primary)
        .width('100%')
        .height(48)
        .onClick((event: ClickEvent, result: PasteButtonOnClickResult) => {
          this.pasteFromClipboard(result);
        })
      this.statusText()
      Row({ space: 10 }) {
        ActionButton({
          label: Strings.t(K.cancel),
          variant: 'text',
          onTap: () => {
            this.mode = 'menu';
            this.status = '';
          }
        })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
    }
    .width('100%')
    .padding({ top: 4 })
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    BottomSheet({
      visible: $visible,
      title: Strings.t(K.addProfile),
      maxHeightRatio: this.mode === 'menu' ? 0.66 : 0.78
    }) {
      if (this.mode === 'menu') {
        this.menu()
      } else if (this.mode === 'paste') {
        this.pasteForm()
      } else {
        this.linkForm()
      }
    }
  }
}
