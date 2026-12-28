/**
 * Empty / coming-soon placeholder: glyph, title, description, optional action.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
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
    Column({ space: 10 }) {
      if (this.icon !== null) {
        Image(this.icon)
          .width(44)
          .height(44)
          .fillColor(this.theme.colors.outline)
          .objectFit(ImageFit.Contain)
          .margin({ bottom: 4 })
      }
      Text(this.title)
        .fontSize(this.theme.scaled(17))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .textAlign(TextAlign.Center)
      if (this.description !== '') {
        Text(this.description)
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .textAlign(TextAlign.Center)
      }
      if (this.actionLabel !== '') {
        ActionButton({ label: this.actionLabel, variant: 'tonal', onTap: () => this.onAction() })
      }
    }
    .width('100%')
    .padding({ left: 32, right: 32, top: 36, bottom: 36 })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
  }
}
