/**
 * Monochrome SVG icon tinted with a theme color.
 *
 * `prefix: true` marks a list-row leading icon: when the theme's
 * `filledPrefixIcons` toggle (FlClash ThemeView → List icons → Filled icons)
 * is on, the glyph is drawn on a filled tonal tile instead of bare.
 * FlClash's per-glyph tones (data / settings / system / connection) are not
 * ported, so the tile is the single primary-container tone.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

@Component
export struct Glyph {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop iconSize: number = 22;
  /** '' = onSurfaceVariant */
  @Prop tint: ResourceColor = '';
  /** Leading icon of a list row: follows theme.filledPrefixIcons. */
  @Prop prefix: boolean = false;
  icon: Resource = $r('app.media.ic_more');

  private color(): ResourceColor {
    return this.tint !== '' ? this.tint : this.theme.colors.onSurfaceVariant;
  }

  build() {
    if (this.prefix && this.theme.filledPrefixIcons) {
      Stack({ alignContent: Alignment.Center }) {
        Image(this.icon)
          .width(this.iconSize)
          .height(this.iconSize)
          .objectFit(ImageFit.Contain)
          .fillColor(this.tint !== '' ? this.tint : this.theme.colors.onPrimaryContainer)
      }
      .width(this.iconSize + 14)
      .height(this.iconSize + 14)
      .borderRadius(12)
      .backgroundColor(this.theme.colors.primaryContainer)
    } else {
      Image(this.icon)
        .width(this.iconSize)
        .height(this.iconSize)
        .objectFit(ImageFit.Contain)
        .fillColor(this.color())
    }
  }
}
