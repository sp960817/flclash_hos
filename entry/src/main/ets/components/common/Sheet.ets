/**
 * Bottom sheet backed by HarmonyOS bindSheet. Call sites stay unchanged:
 *
 *   Stack() {
 *     ...page content...
 *     BottomSheet({ visible: $sheetVisible, title: 'Title' }) { ...content... }
 *   }
 *
 * The system owns the modal layer, drag gesture, drag bar, close button,
 * rounded sheet container, backdrop and safe-area insets. The content stays
 * scrollable and keeps the ThemeSnapshot surface.
 */
import { ThemeManager, ThemeSnapshot, ThemeType } from '../../services/ThemeManager';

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

  private ratio(): number {
    if (this.maxHeightRatio < 0.2) {
      return 0.2;
    }
    if (this.maxHeightRatio > 0.92) {
      return 0.92;
    }
    return this.maxHeightRatio;
  }

  /** Use the system detents instead of a raw percentage so compact sheets
   * hug their content better and large sheets keep native drag behaviour. */
  private sheetHeight(): SheetSize {
    return this.ratio() <= 0.72 ? SheetSize.MEDIUM : SheetSize.LARGE;
  }

  @Builder
  sheetContent() {
    Column() {
      Scroll() {
        Column() {
          this.content()
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 6, bottom: 24 })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.sheetColor())
  }

  build() {
    // The sheet attaches to this invisible 1vp anchor; the overlay is rendered
    // by the window in the system modal layer, above the page. The anchor
    // ignores hit testing so it never competes with page content.
    Row()
      .width(1)
      .height(1)
      .opacity(0)
      .hitTestBehavior(HitTestMode.None)
      .bindSheet($$this.visible, this.sheetContent, {
        height: this.sheetHeight(),
        dragBar: this.showHandle,
        showClose: this.title !== '',
        title: this.title !== '' ? { title: this.title } : undefined,
        preferType: SheetType.BOTTOM,
        maskColor: this.theme.colors.scrim,
        enableOutsideInteractive: true,
        onDisappear: () => {
          this.visible = false;
        }
      })
  }
}
