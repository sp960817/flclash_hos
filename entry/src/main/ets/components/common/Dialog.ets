/**
 * Modal dialog overlay (message + optional body + cancel/confirm).
 * Rendered inside a full-screen Stack like Sheet:
 *
 *   AppDialog({ show: $$this.dialogVisible, title: '...', message: '...',
 *               confirmText: '...', destructive: true, onConfirm: () => {} })
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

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

        Column({ space: 12 }) {
          if (this.title !== '') {
            Text(this.title)
              .fontSize(this.theme.scaled(19))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
          }
          if (this.message !== '') {
            Text(this.message)
              .fontSize(this.theme.scaled(14))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
          }
          this.content()
          Row({ space: 8 }) {
            Blank()
            if (this.cancelText !== '') {
              Text(this.cancelText)
                .fontSize(this.theme.scaled(15))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.primary)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .onClick(() => {
                  this.dismiss();
                })
            }
            if (this.confirmText !== '') {
              Text(this.confirmText)
                .fontSize(this.theme.scaled(15))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.destructive ? this.theme.colors.error : this.theme.colors.primary)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .onClick(() => {
                  this.confirm();
                })
            }
          }
          .width('100%')
          .margin({ top: 4 })
        }
        .width('84%')
        .constraintSize({ maxWidth: 380 })
        .padding(22)
        .borderRadius(26)
        .backgroundColor(this.theme.colors.surfaceContainerHigh)
        .shadow({ radius: 28, color: '#40000000', offsetY: 6 })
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
