/**
 * Search input: iOS 27 filled capsule — 44 high, 20 magnifier, body 17 text,
 * 20 clear glyph.
 */
import { ThemeManager, ThemeSnapshot, ThemeType } from '../../services/ThemeManager';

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
        .width(20)
        .height(20)
        .fillColor(this.theme.colors.onSurfaceVariant)
        .objectFit(ImageFit.Contain)
      TextInput({ text: this.text, placeholder: this.placeholder })
        .fontSize(this.theme.scaled(ThemeType.BODY))
        .fontColor(this.theme.colors.onSurface)
        .placeholderColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .backgroundColor('#00000000')
        .padding({ left: 0, right: 0 })
        .height(44)
        .layoutWeight(1)
        .onChange((value: string) => {
          if (value !== this.text) {
            this.onTextChange(value);
          }
        })
      if (this.text !== '') {
        Image($r('app.media.ic_close'))
          .width(20)
          .height(20)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .objectFit(ImageFit.Contain)
          .onClick(() => {
            this.onTextChange('');
          })
      }
    }
    .width('100%')
    .height(44)
    .padding({ left: 12, right: 12 })
    .borderRadius(22)
    .backgroundColor(this.theme.colors.surfaceContainer)
    .alignItems(VerticalAlign.Center)
  }
}
