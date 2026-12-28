/**
 * Inline loading indicator with optional label.
 */
import { ThemeManager, ThemeSnapshot, ThemeType } from '../../services/ThemeManager';

@Component
export struct LoadingRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop label: string = '';
  @Prop spinnerSize: number = 20;

  build() {
    Row({ space: 10 }) {
      LoadingProgress()
        .width(this.spinnerSize)
        .height(this.spinnerSize)
        .color(this.theme.colors.primary)
      if (this.label !== '') {
        Text(this.label)
          .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_SUBHEADLINE))
      }
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .padding({ top: 16, bottom: 16 })
  }
}
