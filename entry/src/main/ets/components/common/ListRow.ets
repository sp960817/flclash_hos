/**
 * Settings / list row: optional leading glyph, title + subtitle, value,
 * directional system chevron.
 * For switch rows use SwitchRow; for text fields use FormRow.
 */
import { ThemeManager, ThemeSnapshot, ThemeType } from '../../services/ThemeManager';
import { Glyph } from './Glyph';

@Component
export struct ListRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop value: string = '';
  @Prop showChevron: boolean = true;
  @Prop destructive: boolean = false;
  @Prop disabled: boolean = false;
  @Prop compact: boolean = false;
  @Prop tone: string = 'connection';
  icon: Resource | null = null;
  iconTint: string = '';
  onTap: () => void = () => {
  };

  private titleColor(): string {
    if (this.disabled) {
      return this.theme.colors.outline;
    }
    if (this.destructive) {
      return this.theme.colors.error;
    }
    return this.theme.colors.onSurface;
  }

  private leadingTint(): string {
    if (this.iconTint !== '') {
      return this.iconTint;
    }
    if (this.disabled) {
      return this.theme.colors.outline;
    }
    if (this.destructive) {
      return this.theme.colors.error;
    }
    return '';
  }

  private verticalPadding(): number {
    if (this.compact) {
      return 6;
    }
    return 9;
  }

  private rowGap(): number {
    return this.compact ? 6 : 10;
  }

  build() {
    Row({ space: this.rowGap() }) {
      if (this.icon !== null) {
        Glyph({
          icon: this.icon,
          iconSize: 22,
          prefix: true,
          tone: this.tone,
          tint: this.leadingTint()
        })
      }
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontWeight(FontWeight.Normal)
          .fontColor(this.titleColor())
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle !== '') {
          Text(this.subtitle)
            .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.value !== '') {
        Text(this.value)
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '45%' })
      }
      if (this.showChevron) {
        SymbolGlyph($r('sys.symbol.chevron_forward'))
          .fontSize(16)
          .fontColor([this.destructive ? this.theme.colors.error : this.theme.colors.outline])
          .accessibilityLevel('no')
      }
    }
    .width('100%')
    .constraintSize({ minHeight: this.compact ? 40 : 48 })
    .enabled(!this.disabled)
    .padding({ left: 4, right: 4, top: this.verticalPadding(), bottom: this.verticalPadding() })
    .alignItems(VerticalAlign.Center)
    .opacity(this.disabled ? 0.55 : 1)
    .onClick(() => {
      if (!this.disabled) {
        this.onTap();
      }
    })
  }
}
