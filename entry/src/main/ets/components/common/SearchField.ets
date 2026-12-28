/**
 * Search input with leading magnifier glyph and clear button.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

@Component
export struct SearchField {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop text: string = '';
  @Prop placeholder: string = '';
  onTextChange: (value: string) => void = () => {
  };

  build() {
    Row({ space: 8 }) {
      Image($r('app.media.ic_search'))
        .width(18)
        .height(18)
        .fillColor(this.theme.colors.onSurfaceVariant)
        .objectFit(ImageFit.Contain)
      TextInput({ text: this.text, placeholder: this.placeholder })
        .fontSize(this.theme.scaled(15))
        .fontColor(this.theme.colors.onSurface)
        .placeholderColor(this.theme.colors.outline)
        .backgroundColor('#00000000')
        .padding(0)
        .layoutWeight(1)
        .onChange((value: string) => {
          if (value !== this.text) {
            this.onTextChange(value);
          }
        })
      if (this.text !== '') {
        Image($r('app.media.ic_close'))
          .width(16)
          .height(16)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
          .onClick(() => {
            this.onTextChange('');
          })
      }
    }
    .width('100%')
    .height(44)
    .padding({ left: 14, right: 12 })
    .borderRadius(22)
    .backgroundColor(this.theme.colors.surfaceContainer)
    .alignItems(VerticalAlign.Center)
  }
}
