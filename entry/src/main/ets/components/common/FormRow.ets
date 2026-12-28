/**
 * Form row: label + single-line input (text or numeric), optional hint line.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

@Component
export struct FormRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop label: string = '';
  @Prop text: string = '';
  @Prop placeholder: string = '';
  @Prop hint: string = '';
  @Prop numeric: boolean = false;
  @Prop masked: boolean = false;
  @Prop editable: boolean = true;
  onTextChange: (value: string) => void = () => {
  };

  build() {
    Column({ space: 6 }) {
      Row({ space: 12 }) {
        Text(this.label)
          .fontSize(this.theme.scaled(15))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .width('38%')
        TextInput({ text: this.text, placeholder: this.placeholder })
          .type(this.numeric ? InputType.Number : (this.masked ? InputType.Password : InputType.Normal))
          .fontSize(this.theme.scaled(15))
          .fontColor(this.theme.colors.onSurface)
          .placeholderColor(this.theme.colors.outline)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .borderRadius(12)
          .enabled(this.editable)
          .layoutWeight(1)
          .onChange((value: string) => {
            if (value !== this.text) {
              this.onTextChange(value);
            }
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.hint !== '') {
        Text(this.hint)
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 10, bottom: 10 })
    .alignItems(HorizontalAlign.Start)
  }
}
