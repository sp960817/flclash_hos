/**
 * Bottom sheet overlay. Rendered as the LAST child of a full-screen Stack:
 *
 *   Stack() {
 *     ...page content...
 *     Sheet({ visible: $$this.sheetVisible, title: 'Title' }) { ...content... }
 *   }
 *
 * Tapping the scrim or the grabber closes it. Content scrolls when tall.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

@Component
export struct BottomSheet {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Link visible: boolean;
  @Prop title: string = '';
  /** Fraction of the screen height the sheet may occupy (0.2 - 0.92). */
  @Prop maxHeightRatio: number = 0.82;
  @Prop showHandle: boolean = true;
  @BuilderParam content: () => void = this.empty;

  @Builder
  empty() {
  }

  private close(): void {
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseIn }, () => {
      this.visible = false;
    });
  }

  private ratio(): number {
    if (this.maxHeightRatio < 0.2) {
      return 0.2;
    }
    if (this.maxHeightRatio > 0.92) {
      return 0.92;
    }
    return this.maxHeightRatio;
  }

  build() {
    if (this.visible) {
      Stack({ alignContent: Alignment.Bottom }) {
        // scrim
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(this.theme.colors.scrim)
          .onClick(() => {
            this.close();
          })

        // sheet panel
        Column() {
          if (this.showHandle) {
            Row()
              .width(36)
              .height(4)
              .borderRadius(2)
              .backgroundColor(this.theme.colors.outlineVariant)
              .margin({ top: 10, bottom: 4 })
          }
          if (this.title !== '') {
            Row() {
              Text(this.title)
                .fontSize(this.theme.scaled(18))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .layoutWeight(1)
              Image($r('app.media.ic_close'))
                .width(20)
                .height(20)
                .fillColor(this.theme.colors.onSurfaceVariant)
                .objectFit(ImageFit.Contain)
                .padding(6)
                .onClick(() => {
                  this.close();
                })
            }
            .width('100%')
            .padding({ left: 20, right: 12, top: 8, bottom: 8 })
            .alignItems(VerticalAlign.Center)
          }
          Scroll() {
            Column() {
              this.content()
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: 24 })
          }
          .scrollBar(BarState.Off)
          .constraintSize({ maxHeight: '100%' })
        }
        .width('100%')
        .constraintSize({ maxHeight: '92%' })
        .borderRadius({ topLeft: 26, topRight: 26 })
        .backgroundColor(this.theme.colors.surface)
        .shadow({ radius: 24, color: '#33000000', offsetY: -4 })
        .transition(TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: 200, curve: Curve.EaseOut }))
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY.animation({ duration: 160 }))
    }
  }
}
