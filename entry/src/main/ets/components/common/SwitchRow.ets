/**
 * Toggle row: title (+ optional subtitle) with a Switch on the trailing edge.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

@Component
export struct SwitchRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop isOn: boolean = false;
  @Prop interactive: boolean = true;
  onToggle: (value: boolean) => void = () => {
  };

  build() {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(this.theme.scaled(16))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
        if (this.subtitle !== '') {
          Text(this.subtitle)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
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
    .padding({ left: 4, right: 4, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }
}
