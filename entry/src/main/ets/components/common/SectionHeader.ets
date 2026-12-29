/**
 * Grouped list section header with optional caption and trailing action text.
 */
import { ThemeManager, ThemeSnapshot, ThemeSpace, ThemeType } from '../../services/ThemeManager';

@Component
export struct SectionHeader {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop action: string = '';
  @Prop caption: string = '';
  @Prop inset: number = 4;
  onAction: () => void = () => {
  };

  build() {
    Column() {
      Row() {
        Text(this.title)
          .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
          .layoutWeight(1)
        if (this.action !== '') {
          Button(this.action, { type: ButtonType.Capsule, stateEffect: true })
            .backgroundColor(Color.Transparent)
            .constraintSize({ minHeight: 36 })
            .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 8, right: 4, top: 2, bottom: 2 })
            .onClick(() => {
              this.onAction();
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.caption !== '') {
        Text(this.caption)
          .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
          .margin({ top: 2 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: this.inset, right: this.inset, top: ThemeSpace.SECTION_TOP, bottom: ThemeSpace.SECTION_BOTTOM })
  }
}
