/**
 * Circular top-bar action built on the native Button + SymbolGlyph pair.
 * tones: tonal (subtle container) | plain | accent (primary container) | primary.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

@Component
export struct HeaderAction {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop symbol: Resource = $r('sys.symbol.ellipsis_circle');
  @Prop label: string = '';
  @Prop tone: string = 'tonal';
  @Prop isEnabled: boolean = true;
  @Prop busy: boolean = false;
  @Prop buttonSize: number = 42;
  onTap: () => void = () => {
  };

  private fillColor(): string {
    if (!this.isEnabled) {
      return this.tone === 'plain' ? '#00000000' : this.theme.colors.surfaceContainer;
    }
    if (this.tone === 'primary') {
      return this.theme.colors.primary;
    }
    if (this.tone === 'accent') {
      return this.theme.colors.primaryContainer;
    }
    if (this.tone === 'plain') {
      return '#00000000';
    }
    return this.theme.colors.surfaceContainer;
  }

  private foreground(): string {
    if (!this.isEnabled) {
      return this.theme.colors.onSurfaceVariant;
    }
    if (this.tone === 'primary') {
      return this.theme.colors.onPrimary;
    }
    if (this.tone === 'accent') {
      return this.theme.colors.onPrimaryContainer;
    }
    return this.theme.colors.onSurfaceVariant;
  }

  build() {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      if (this.busy) {
        LoadingProgress()
          .width(20)
          .height(20)
          .color(this.foreground())
      } else {
        SymbolGlyph(this.symbol)
          .fontSize(22)
          .fontWeight(FontWeight.Medium)
          .fontColor([this.foreground()])
          .renderingStrategy(SymbolRenderingStrategy.MULTIPLE_OPACITY)
      }
    }
    .width(this.buttonSize)
    .height(this.buttonSize)
    .padding(0)
    .borderRadius(this.buttonSize / 2)
    .backgroundColor(this.fillColor())
    .enabled(this.isEnabled)
    .opacity(this.isEnabled || this.busy ? 1 : 0.55)
    .accessibilityText(this.label)
    .onClick(() => {
      if (this.isEnabled) {
        this.onTap();
      }
    })
  }
}
