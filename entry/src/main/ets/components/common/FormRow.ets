/**
 * Form row: label + bare input set against the end of the row (iOS grouped
 * form style — no fill or stroke; focus is the field's only outline) plus an
 * optional footnote hint under it.
 */
import { ThemeManager, ThemeSnapshot, ThemeType } from '../../services/ThemeManager';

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
    Column({ space: 4 }) {
      Row({ space: 16 }) {
        Text(this.label)
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '50%' })
        TextInput({ text: this.text, placeholder: this.placeholder })
          .type(this.numeric ? InputType.Number : (this.masked ? InputType.Password : InputType.Normal))
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurface)
          .placeholderColor(this.theme.colors.outline)
          .fontFamily(this.theme.fontFamily)
          .textAlign(TextAlign.End)
          .backgroundColor('#00000000')
          .padding({ left: 0, right: 0 })
          .height(40)
          .enabled(this.editable)
          .layoutWeight(1)
          .onChange((value: string) => {
            if (value !== this.text) {
              this.onTextChange(value);
            }
          })
      }
      .width('100%')
      .padding({ top: 4, bottom: 4 })
      .alignItems(VerticalAlign.Center)

      if (this.hint !== '') {
        Text(this.hint)
          .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 4, right: 4 })
    .alignItems(HorizontalAlign.Start)
  }
}
