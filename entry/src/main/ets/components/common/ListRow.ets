/**
 * Settings / list row: optional leading glyph, title + subtitle, value,
 * chevron. For switch rows use SwitchRow; for text fields use FormRow.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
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

  build() {
    Row({ space: 12 }) {
      if (this.icon !== null) {
        Glyph({ icon: this.icon, iconSize: 22, prefix: true, tint: this.iconTint !== '' ? this.iconTint : this.titleColor() })
      }
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(this.theme.scaled(16))
          .fontWeight(FontWeight.Normal)
          .fontColor(this.titleColor())
          .fontFamily(this.theme.fontFamily)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle !== '') {
          Text(this.subtitle)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.value !== '') {
        Text(this.value)
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '45%' })
      }
      if (this.showChevron) {
        Glyph({ icon: $r('app.media.ic_chevron_right'), iconSize: 20, tint: this.theme.colors.outline })
      }
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: this.compact ? 8 : 12, bottom: this.compact ? 8 : 12 })
    .alignItems(VerticalAlign.Center)
    .opacity(this.disabled ? 0.6 : 1)
    .onClick(() => {
      if (!this.disabled) {
        this.onTap();
      }
    })
  }
}
