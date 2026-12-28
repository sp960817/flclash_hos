/**
 * Search input built on the HarmonyOS Search component. The native control
 * provides the magnifier, editable text, keyboard submit/caret and the clear
 * button; colours and typography remain tied to ThemeSnapshot.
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
    Search({ value: this.text, placeholder: this.placeholder })
      .width('100%')
      .height(46)
      .backgroundColor(this.theme.colors.surfaceContainer)
      .borderRadius(23)
      .fontColor(this.theme.colors.onSurface)
      .textFont({
        size: this.theme.scaled(ThemeType.BODY),
        family: this.theme.fontFamily
      })
      .placeholderColor(this.theme.colors.onSurfaceVariant)
      .placeholderFont({
        size: this.theme.scaled(ThemeType.BODY),
        family: this.theme.fontFamily
      })
      .searchIcon({
        size: 20,
        color: this.theme.colors.onSurfaceVariant
      })
      .cancelButton({
        style: CancelButtonStyle.INPUT,
        icon: {
          size: 18,
          color: this.theme.colors.onSurfaceVariant
        }
      })
      .caretStyle({
        width: 2,
        color: this.theme.colors.primary
      })
      .enableKeyboardOnFocus(true)
      .enableHapticFeedback(true)
      .onChange((value: string) => {
        if (value !== this.text) {
          this.onTextChange(value);
        }
      })
  }
}
