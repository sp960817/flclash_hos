/**
 * Action button with FlClash-like variants: filled | tonal | outlined | text | destructive.
 * Filled: primary capsule with onPrimary label. Tonal: neutral gray capsule with primary label
 * (iOS gray button), never a tonal container fill. Outline only stays for outlined/destructive.
 */
import { ThemeManager, ThemeSnapshot, ThemeType } from '../../services/ThemeManager';

@Component
export struct ActionButton {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop label: string = '';
  @Prop variant: string = 'filled';
  @Prop isEnabled: boolean = true;
  @Prop stretch: boolean = false;
  icon: Resource | null = null;
  onTap: () => void = () => {
  };

  private bg(): string {
    if (this.variant === 'filled') {
      return this.theme.colors.primary;
    }
    if (this.variant === 'tonal') {
      return this.theme.colors.surfaceContainer;
    }
    return '#00000000';
  }

  private fg(): string {
    if (this.variant === 'filled') {
      return this.theme.colors.onPrimary;
    }
    if (this.variant === 'destructive') {
      return this.theme.colors.error;
    }
    return this.theme.colors.primary;
  }

  private accent(): string {
    if (this.variant === 'destructive') {
      return this.theme.colors.error;
    }
    return this.theme.colors.primary;
  }

  private strokeWidth(): number {
    return this.variant === 'outlined' || this.variant === 'destructive' ? 1 : 0;
  }

  private strokeColor(): string {
    return this.strokeWidth() > 0 ? this.accent() : '#00000000';
  }

  private click(): void {
    if (this.isEnabled) {
      this.onTap();
    }
  }

  @Builder
  labelBox() {
    Row({ space: 8 }) {
      if (this.icon !== null) {
        Image(this.icon)
          .width(18)
          .height(18)
          .fillColor(this.fg())
          .objectFit(ImageFit.Contain)
      }
      Text(this.label)
        .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.fg())
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(ThemeType.LINE_SUBHEADLINE))
    }
    .height(44)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 20, right: 20 })
    .borderRadius(22)
    .backgroundColor(this.bg())
    .border({ width: this.strokeWidth(), color: this.strokeColor() })
    .opacity(this.isEnabled ? 1 : 0.4)
    .onClick(() => {
      this.click();
    })
  }

  build() {
    if (this.stretch) {
      Row() {
        this.labelBox()
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
    } else {
      Row() {
        this.labelBox()
      }
      .justifyContent(FlexAlign.Start)
    }
  }
}
