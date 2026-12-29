/**
 * Monochrome SVG icon tinted with a theme color.
 *
 * `prefix: true` marks a list-row leading icon: when the theme's
 * `filledPrefixIcons` toggle (FlClash ThemeView → List icons → Filled icons)
 * is on, the glyph is drawn as a 20 dp glyph on a 30 dp tonal tile (FlClash
 * GlyphBadge) instead of a bare 22 dp glyph. `tone` picks the tile's hue group
 * (connection / data / settings / system).
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

@Component
export struct Glyph {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop iconSize: number = 22;
  /** '' = onSurfaceVariant */
  @Prop tint: string = '';
  /** Leading icon of a list row: follows theme.filledPrefixIcons. */
  @Prop prefix: boolean = false;
  /** Filled-tile hue group: connection | data | settings | system. */
  @Prop tone: string = 'connection';
  icon: Resource = $r('app.media.ic_more');

  private color(): string {
    return this.tint !== '' ? this.tint : this.theme.colors.onSurfaceVariant;
  }

  private plate(): string {
    if (this.theme.colorStyle === 'monochrome') {
      return this.theme.colors.surfaceContainer;
    }
    if (this.tone === 'data') {
      return this.theme.isDark ? '#123A5C' : '#DCEEFF';
    }
    if (this.tone === 'settings') {
      return this.theme.isDark ? '#34296B' : '#E9E2FF';
    }
    if (this.tone === 'system') {
      return this.theme.isDark ? '#1B4034' : '#D8F2E7';
    }
    return this.theme.colors.primaryContainer;
  }

  private ink(): string {
    if (this.tint !== '' && this.tint !== this.theme.colors.onSurfaceVariant) {
      return this.tint;
    }
    if (this.theme.colorStyle === 'monochrome') {
      return this.theme.colors.onSurface;
    }
    if (this.tone === 'data') {
      return this.theme.isDark ? '#A9D6FF' : '#0B4F8A';
    }
    if (this.tone === 'settings') {
      return this.theme.isDark ? '#D5C8FF' : '#43308F';
    }
    if (this.tone === 'system') {
      return this.theme.isDark ? '#A6E5C8' : '#0E5B43';
    }
    return this.theme.colors.onPrimaryContainer;
  }

  build() {
    if (this.prefix && this.theme.filledPrefixIcons) {
      Stack({ alignContent: Alignment.Center }) {
        Image(this.icon)
          .width(20)
          .height(20)
          .objectFit(ImageFit.Contain)
          .fillColor(this.ink())
      }
      .width(30)
      .height(30)
      .borderRadius(9)
      .backgroundColor(this.plate())
    } else {
      Image(this.icon)
        .width(this.iconSize)
        .height(this.iconSize)
        .objectFit(ImageFit.Contain)
        .fillColor(this.color())
    }
  }
}
