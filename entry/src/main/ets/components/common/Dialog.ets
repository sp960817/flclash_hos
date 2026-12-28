/**
 * Alert dialog overlay (UIAlertController-like: 320 max wide, corner 34,
 * left-aligned 17 semibold title + 15 body, 48 high capsule buttons with 16
 * side/bottom margins and 8 gap; preferred action filled primary, the other
 * gray, destructive in error text).
 *
 *   AppDialog({ show: $$this.dialogVisible, title: '...', message: '...',
 *               confirmText: '...', destructive: true, onConfirm: () => {} })
 */
import { ThemeManager, ThemeSnapshot, ThemeRadius, ThemeType } from '../../services/ThemeManager';

@Component
export struct AppDialog {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Link show: boolean;
  @Prop title: string = '';
  @Prop message: string = '';
  @Prop confirmText: string = '';
  @Prop cancelText: string = '';
  @Prop destructive: boolean = false;
  @BuilderParam content: () => void = this.empty;
  onConfirm: () => void = () => {
  };
  onCancel: () => void = () => {
  };

  @Builder
  empty() {
  }

  private dismiss(): void {
    this.getUIContext().animateTo({ duration: 140, curve: Curve.EaseIn }, () => {
      this.show = false;
    });
    this.onCancel();
  }

  private confirm(): void {
    this.getUIContext().animateTo({ duration: 140, curve: Curve.EaseIn }, () => {
      this.show = false;
    });
    this.onConfirm();
  }

  private grayFill(): string {
    return this.theme.isDark ? this.theme.colors.surfaceContainerHigh : this.theme.colors.surfaceContainer;
  }

  @Builder
  dialogButton(label: string, kind: string) {
    Row() {
      Text(label)
        .fontSize(this.theme.scaled(ThemeType.BODY))
        .fontWeight(FontWeight.Medium)
        .fontColor(kind === 'confirm' && !this.destructive
          ? this.theme.colors.onPrimary
          : (kind === 'confirm' && this.destructive ? this.theme.colors.error : this.theme.colors.primary))
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .height(48)
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .borderRadius(24)
    .backgroundColor(kind === 'confirm' && !this.destructive ? this.theme.colors.primary : this.grayFill())
    .onClick(() => {
      if (kind === 'confirm') {
        this.confirm();
      } else {
        this.dismiss();
      }
    })
  }

  build() {
    if (this.show) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(this.theme.colors.scrim)
          .onClick(() => {
            this.dismiss();
          })

        Column({ space: 4 }) {
          if (this.title !== '') {
            Text(this.title)
              .fontSize(this.theme.scaled(ThemeType.HEADLINE))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
              .textAlign(TextAlign.Start)
              .width('100%')
              .padding({ left: 22, right: 22 })
          }
          if (this.message !== '') {
            Text(this.message)
              .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .lineHeight(this.theme.scaled(ThemeType.LINE_SUBHEADLINE))
              .textAlign(TextAlign.Start)
              .width('100%')
              .padding({ left: 22, right: 22, top: 3 })
          }
          Column() {
            this.content()
          }
          .width('100%')
          .padding({ left: 22, right: 22 })
          if (this.cancelText !== '' || this.confirmText !== '') {
            Row({ space: 8 }) {
              if (this.cancelText !== '') {
                this.dialogButton(this.cancelText, 'cancel')
              }
              if (this.confirmText !== '') {
                this.dialogButton(this.confirmText, 'confirm')
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 20, bottom: 16 })
          } else {
            Row().height(20)
          }
        }
        .width('84%')
        .constraintSize({ maxWidth: 320 })
        .padding({ top: 22 })
        .borderRadius(ThemeRadius.ALERT)
        .backgroundColor(this.theme.floatingColor())
        .shadow({ radius: 30, color: '#1F000000', offsetY: 8 })
        .onClick(() => {
          // swallow clicks so they do not reach the scrim
        })
      }
      .width('100%')
      .height('100%')
      .transition(TransitionEffect.OPACITY.animation({ duration: 140 }))
    }
  }
}
