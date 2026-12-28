/**
 * Bottom sheet overlay. Rendered as the LAST child of a full-screen Stack:
 *
 *   Stack() {
 *     ...page content...
 *     Sheet({ visible: $$this.sheetVisible, title: 'Title' }) { ...content... }
 *   }
 *
 * Tapping the scrim or the close button closes it. Content scrolls when tall.
 * Panel takes the page level in light and one level up in dark (FlClash
 * elevated sheets); rounded top corners 32.
 */
import { ThemeManager, ThemeSnapshot, ThemeRadius, ThemeType } from '../../services/ThemeManager';
import { Glyph } from './Glyph';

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

  private maxHeightValue(): string {
    return Math.round(this.ratio() * 100).toString() + '%';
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
              .height(5)
              .borderRadius(2.5)
              .backgroundColor(this.theme.colors.outlineVariant)
              .margin({ top: 8, bottom: 4 })
          }
          if (this.title !== '') {
            Row() {
              Row() {
                Glyph({ icon: $r('app.media.ic_close'), iconSize: 20, tint: this.theme.colors.onSurfaceVariant })
              }
              .width(36)
              .height(36)
              .justifyContent(FlexAlign.Center)
              .borderRadius(18)
              .onClick(() => {
                this.close();
              })
              Text(this.title)
                .fontSize(this.theme.scaled(ThemeType.HEADLINE))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
                .textAlign(TextAlign.Center)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .layoutWeight(1)
              Row()
                .width(36)
                .height(36)
            }
            .width('100%')
            .height(52)
            .padding({ left: 10, right: 10 })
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
        .constraintSize({ maxHeight: this.maxHeightValue() })
        .borderRadius({ topLeft: ThemeRadius.SHEET, topRight: ThemeRadius.SHEET })
        .backgroundColor(this.theme.sheetColor())
        .shadow({ radius: 24, color: '#26000000', offsetY: -4 })
        .transition(TransitionEffect.move(TransitionEdge.BOTTOM).animation({ duration: 220, curve: Curve.EaseOut }))
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY.animation({ duration: 160 }))
    }
  }
}
