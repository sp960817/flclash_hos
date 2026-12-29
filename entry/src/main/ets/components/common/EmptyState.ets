/**
 * Empty / coming-soon placeholder: glyph, title, description, optional action.
 */
import { ThemeManager, ThemeSnapshot, ThemeType } from '../../services/ThemeManager';
import { ActionButton } from './ActionButton';

@Component
export struct EmptyState {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop description: string = '';
  @Prop actionLabel: string = '';
  icon: Resource | null = null;
  onAction: () => void = () => {
  };

  build() {
    Column({ space: 8 }) {
      Stack() {
        if (this.icon !== null) {
          Image(this.icon)
            .width(30)
            .height(30)
            .fillColor(this.theme.colors.onSurfaceVariant)
            .objectFit(ImageFit.Contain)
        } else {
          SymbolGlyph($r('sys.symbol.info_circle'))
            .fontSize(30)
            .fontColor([this.theme.colors.onSurfaceVariant])
        }
      }
      .width(60)
      .height(60)
      .borderRadius(30)
      .backgroundColor(this.theme.colors.surfaceContainer)
      .accessibilityLevel('no')
      .margin({ bottom: 4 })
      Text(this.title)
        .fontSize(this.theme.scaled(ThemeType.HEADLINE))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
        .textAlign(TextAlign.Center)
      if (this.description !== '') {
        Text(this.description)
          .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_SUBHEADLINE))
          .textAlign(TextAlign.Center)
      }
      if (this.actionLabel !== '') {
        ActionButton({ label: this.actionLabel, variant: 'tonal', onTap: () => this.onAction() })
          .margin({ top: 8 })
      }
    }
    .width('100%')
    .padding({ left: 32, right: 32, top: 36, bottom: 36 })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }
}
