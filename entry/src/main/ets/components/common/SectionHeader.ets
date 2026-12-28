/**
 * Section title with optional caption and trailing action text.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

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
          .fontSize(this.theme.scaled(14))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        if (this.action !== '') {
          Text(this.action)
            .fontSize(this.theme.scaled(13))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 8, right: 4, top: 4, bottom: 4 })
            .onClick(() => {
              this.onAction();
            })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.caption !== '') {
        Text(this.caption)
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .margin({ top: 2 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: this.inset, right: this.inset, top: 14, bottom: 6 })
  }
}
