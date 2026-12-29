import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

@Component
export struct FormIconButton {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop symbol: Resource = $r('sys.symbol.square_and_pencil');
  @Prop label: string = '';
  @Prop destructive: boolean = false;
  onTap: () => void = () => {};

  build() {
    Button({ type: ButtonType.Circle }) {
      SymbolGlyph(this.symbol)
        .fontSize(19)
        .fontColor([this.destructive ? this.theme.colors.error : this.theme.colors.onSurfaceVariant])
    }
    .width(40)
    .height(40)
    .padding(0)
    .backgroundColor(Color.Transparent)
    .accessibilityText(this.label)
    .bindTips(this.label)
    .onClick(() => this.onTap())
  }
}
