/**
 * Monochrome SVG icon tinted with a theme color.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

@Component
export struct Glyph {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop iconSize: number = 22;
  /** '' = onSurfaceVariant */
  @Prop tint: ResourceColor = '';
  icon: Resource = $r('app.media.ic_more');

  build() {
    Image(this.icon)
      .width(this.iconSize)
      .height(this.iconSize)
      .objectFit(ImageFit.Contain)
      .fillColor(this.tint !== '' ? this.tint : this.theme.colors.onSurfaceVariant)
  }
}
