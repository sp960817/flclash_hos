/**
 * Visual primitives for the settings pages, following FlClash v0.9.7's
 * inset-grouped list design (prism_ui ListHeader / ListRow / ListFooter):
 * a headline above a 26-radius group surface, hairline row separators,
 * a footnote below the group, whole-row toggles, trailing value + picker rows
 * for option pickers, and bare end-aligned inputs for form rows.
 */
import { ThemeManager, ThemeRadius, ThemeSnapshot, ThemeSpace, ThemeType } from '../../services/ThemeManager';
import { Glyph } from '../common/Glyph';

export const SETTINGS_CARD_RADIUS: number = ThemeRadius.CARD;
export const SETTINGS_ROW_INSET: number = ThemeSpace.PAGE;
const ROW_MIN_HEIGHT: number = 52;

/** '#RRGGBB' with alpha folded in as '#AARRGGBB'; returns the input unchanged otherwise. */
export function withAlpha(color: string, alpha: number): string {
  if (color.length !== 7 || color.charAt(0) !== '#') {
    return color;
  }
  let clamped: number = alpha;
  if (clamped < 0) {
    clamped = 0;
  }
  if (clamped > 1) {
    clamped = 1;
  }
  let hex: string = Math.round(clamped * 255).toString(16).toUpperCase();
  if (hex.length < 2) {
    hex = '0' + hex;
  }
  return '#' + hex + color.substring(1);
}

/** Hairline between grouped rows: onSurface at 14%, starting at the row text inset. */
@Component
export struct SettingsDivider {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();

  build() {
    Row() {
      Row()
        .height(0.5)
        .layoutWeight(1)
        .backgroundColor(withAlpha(this.theme.colors.onSurface, 0.14))
    }
    .width('100%')
    .padding({ left: SETTINGS_ROW_INSET, right: SETTINGS_ROW_INSET })
  }
}

/** Section headline + grouped card + footnote. */
@Component
export struct SettingsSection {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop footer: string = '';
  @BuilderParam content: () => void = this.empty;

  @Builder
  empty() {
  }

  build() {
    Column() {
      if (this.title !== '') {
        Text(this.title)
          .fontSize(this.theme.scaled(ThemeType.HEADLINE))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
          .width('100%')
          .padding({ left: SETTINGS_ROW_INSET, right: SETTINGS_ROW_INSET, bottom: 6 })
      }

      Column() {
        this.content()
      }
      .width('100%')
      .borderRadius(SETTINGS_CARD_RADIUS)
      .backgroundColor(this.theme.colors.surface)
      .clip(true)

      if (this.footer !== '') {
        Text(this.footer)
          .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
          .width('100%')
          .padding({ left: SETTINGS_ROW_INSET, right: SETTINGS_ROW_INSET, top: 6 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ top: 16 })
  }
}

/** Toggle row: tap the label, the padding or the switch; the whole row toggles. */
@Component
export struct SettingsToggleRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop isOn: boolean = false;
  @Prop interactive: boolean = true;
  onToggle: (value: boolean) => void = () => {
  };
  private lastEmitted: boolean = false;
  private lastEmitAt: number = 0;

  private emit(value: boolean): void {
    if (!this.interactive) {
      return;
    }
    const now: number = Date.now();
    if (value === this.lastEmitted && now - this.lastEmitAt < 50) {
      return;
    }
    this.lastEmitted = value;
    this.lastEmitAt = now;
    this.onToggle(value);
  }

  build() {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle !== '') {
          Text(this.subtitle)
            .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(ThemeType.LINE_SUBHEADLINE))
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: this.isOn })
        .selectedColor(this.theme.colors.primary)
        .switchPointColor(this.theme.colors.onPrimary)
        .enabled(this.interactive)
        .opacity(this.interactive ? 1 : 0.45)
        .onChange((value: boolean) => {
          if (value !== this.isOn) {
            this.emit(value);
          }
        })
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_MIN_HEIGHT })
    .padding({ left: SETTINGS_ROW_INSET, right: SETTINGS_ROW_INSET, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.emit(!this.isOn);
    })
  }
}

/** Row that opens a page (chevron) or an in-place dialog (showChevron false). */
@Component
export struct SettingsLinkRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop showChevron: boolean = true;
  @Prop disabled: boolean = false;
  onTap: () => void = () => {
  };

  build() {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle !== '') {
          Text(this.subtitle)
            .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(ThemeType.LINE_SUBHEADLINE))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.showChevron) {
        Glyph({
          icon: $r('app.media.ic_chevron_right'),
          iconSize: 20,
          tint: withAlpha(this.theme.colors.onSurface, 0.38)
        })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_MIN_HEIGHT })
    .padding({ left: SETTINGS_ROW_INSET, right: SETTINGS_ROW_INSET, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .opacity(this.disabled ? 0.45 : 1)
    .onClick(() => {
      if (!this.disabled) {
        this.onTap();
      }
    })
  }
}

/** Option row: current value + picker at the trailing edge; tap opens the options. */
@Component
export struct SettingsOptionRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop value: string = '';
  onTap: () => void = () => {
  };

  build() {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle !== '') {
          Text(this.subtitle)
            .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(ThemeType.LINE_SUBHEADLINE))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.value)
        .fontSize(this.theme.scaled(ThemeType.BODY))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: '45%' })

      Image($r('app.media.ic_chevron_right'))
        .width(16)
        .height(16)
        .objectFit(ImageFit.Contain)
        .fillColor(withAlpha(this.theme.colors.onSurfaceVariant, 0.6))
        .rotate({ angle: 90 })
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_MIN_HEIGHT })
    .padding({ left: SETTINGS_ROW_INSET, right: SETTINGS_ROW_INSET, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onTap();
    })
  }
}

/** Read-only label/value row. */
@Component
export struct SettingsInfoRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop value: string = '';

  build() {
    Row({ space: 12 }) {
      Text(this.title)
        .fontSize(this.theme.scaled(ThemeType.BODY))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
        .layoutWeight(1)
      Text(this.value)
        .fontSize(this.theme.scaled(ThemeType.BODY))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
        .textAlign(TextAlign.End)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: '55%' })
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_MIN_HEIGHT })
    .padding({ left: SETTINGS_ROW_INSET, right: SETTINGS_ROW_INSET, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }
}

/** Bare end-aligned input row for grouped forms; hint renders as the row's note. */
@Component
export struct SettingsInputRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop label: string = '';
  @Prop text: string = '';
  @Prop placeholder: string = '';
  @Prop hint: string = '';
  @Prop numeric: boolean = false;
  @Prop masked: boolean = false;
  @Prop editable: boolean = true;
  onTextChange: (value: string) => void = () => {
  };

  build() {
    Column({ space: 4 }) {
      Row({ space: 12 }) {
        Text(this.label)
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '48%' })

        TextInput({ text: this.text, placeholder: this.placeholder })
          .type(this.numeric ? InputType.Number : (this.masked ? InputType.Password : InputType.Normal))
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurface)
          .placeholderColor(withAlpha(this.theme.colors.onSurfaceVariant, 0.6))
          .fontFamily(this.theme.fontFamily)
          .textAlign(TextAlign.End)
          .backgroundColor('#00000000')
          .borderRadius(0)
          .padding({ left: 8, right: 0, top: 4, bottom: 4 })
          .layoutWeight(1)
          .enabled(this.editable)
          .onChange((value: string) => {
            if (value !== this.text) {
              this.onTextChange(value);
            }
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.hint !== '') {
        Text(this.hint)
          .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: SETTINGS_ROW_INSET, right: SETTINGS_ROW_INSET, top: 10, bottom: 10 })
    .alignItems(HorizontalAlign.Start)
  }
}

/** Leading-glyph action row inside a group (add entry, add user agent). */
@Component
export struct SettingsActionRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop accent: boolean = true;
  @Prop isEnabled: boolean = true;
  icon: Resource = $r('app.media.ic_add');
  onTap: () => void = () => {
  };

  private tint(): string {
    if (!this.isEnabled) {
      return this.theme.colors.outline;
    }
    return this.accent ? this.theme.colors.primary : this.theme.colors.onSurface;
  }

  build() {
    Row({ space: 10 }) {
      Glyph({ icon: this.icon, iconSize: 22, tint: this.tint() })
      Text(this.title)
        .fontSize(this.theme.scaled(ThemeType.BODY))
        .fontWeight(this.accent ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.tint())
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_MIN_HEIGHT })
    .padding({ left: SETTINGS_ROW_INSET, right: SETTINGS_ROW_INSET, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      if (this.isEnabled) {
        this.onTap();
      }
    })
  }
}

/** Selectable row with a leading check mark (locale, override entries, user agents). */
@Component
export struct SettingsCheckRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop selected: boolean = false;
  onTap: () => void = () => {
  };

  build() {
    Row({ space: 8 }) {
      Stack({ alignContent: Alignment.Center }) {
        if (this.selected) {
          Glyph({ icon: $r('app.media.ic_check'), iconSize: 20, tint: this.theme.colors.primary })
        }
      }
      .width(24)
      .height(24)

      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle !== '') {
          Text(this.subtitle)
            .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(ThemeType.LINE_SUBHEADLINE))
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: ROW_MIN_HEIGHT })
    .padding({ left: SETTINGS_ROW_INSET, right: SETTINGS_ROW_INSET, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onTap();
    })
  }
}
