/**
 * Settings / list row: optional leading glyph, title + subtitle, value,
 * chevron. iOS inset-grouped metrics (FlClash ListRow): body 17 title, 13
 * footnote subtitle, one-line 15 dp vertical padding, two-line 10 dp.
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
    // Card pages keep their own inset, so rows stay compact enough to land
    // near the 53 / 62 dp inset-grouped heights once that inset is added.
    return this.subtitle !== '' ? 8 : 9;
  }

  private rowGap(): number {
    if (this.icon === null) {
      return 0;
    }
    return this.theme.filledPrefixIcons ? 12 : 14;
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
        Glyph({
          icon: $r('app.media.ic_chevron_right'),
          iconSize: 20,
          tint: this.destructive ? this.theme.colors.error : this.theme.colors.onSurfaceVariant
        })
      }
    }
    .width('100%')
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
