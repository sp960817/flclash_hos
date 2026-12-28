/**
 * Toggle row: title (+ optional subtitle) with a Switch on the trailing edge.
 * Same inset-grouped row metrics as ListRow.
 */
import { ThemeManager, ThemeSnapshot, ThemeType } from '../../services/ThemeManager';

@Component
export struct SwitchRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop isOn: boolean = false;
  @Prop interactive: boolean = true;
  onToggle: (value: boolean) => void = () => {
  };

  private verticalPadding(): number {
    return this.subtitle !== '' ? 6 : 5;
  }

  build() {
    Row({ space: 14 }) {
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
        if (this.subtitle !== '') {
          Text(this.subtitle)
            .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: this.isOn })
        .selectedColor(this.theme.colors.primary)
        .switchPointColor(this.theme.colors.onPrimary)
        .enabled(this.interactive)
        .onChange((value: boolean) => {
          if (value !== this.isOn) {
            this.onToggle(value);
          }
        })
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: this.verticalPadding(), bottom: this.verticalPadding() })
    .alignItems(VerticalAlign.Center)
  }
}
