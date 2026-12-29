/**
 * Grouped surface for content and settings.
 * Usage: Card({ inset: 12 }) { ...content... }
 * inset = content padding, cornerRadius = corner radius,
 * fill = '' | 'container' | 'high' | 'primary' | '#RRGGBB'.
 * Cards draw no border and no shadow; depth comes from surface tone.
 */
import { ThemeManager, ThemeSnapshot, ThemeRadius, ThemeSpace } from '../../services/ThemeManager';

@Component
export struct Card {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop inset: number = ThemeSpace.CARD;
  @Prop cornerRadius: number = ThemeRadius.CARD;
  /** '' = theme surface; 'container' = surfaceContainer; or any '#RRGGBB'. */
  @Prop fill: string = '';
  @BuilderParam content: () => void = this.empty;

  @Builder
  empty() {
  }

  private bg(): string {
    if (this.fill === 'container') {
      return this.theme.colors.surfaceContainer;
    }
    if (this.fill === 'high') {
      return this.theme.colors.surfaceContainerHigh;
    }
    if (this.fill === 'primary') {
      return this.theme.colors.primaryContainer;
    }
    if (this.fill !== '') {
      return this.fill;
    }
    return this.theme.colors.surface;
  }

  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(this.inset)
    .borderRadius(this.cornerRadius)
    .backgroundColor(this.bg())
  }
}
