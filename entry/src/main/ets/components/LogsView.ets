import { AppStore } from '../services/AppStore';
import { LogItem, formatTime } from '../services/Models';

@Component
export struct LogsView {
  @State logs: LogItem[] = [];
  @State level: string = 'all';
  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.unsub = this.store.subscribe(() => {
      this.logs = this.store.logs.slice(0, 200);
    });
    this.logs = this.store.logs.slice(0, 200);
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private filtered(): LogItem[] {
    if (this.level === 'all') {
      return this.logs;
    }
    return this.logs.filter((l: LogItem) => l.level.indexOf(this.level) >= 0);
  }

  private levelColor(item: LogItem): ResourceColor {
    if (item.level.indexOf('error') >= 0) {
      return $r('app.color.error_text');
    }
    if (item.level.indexOf('warn') >= 0) {
      return $r('app.color.warning');
    }
    return $r('app.color.primary_text');
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        ForEach(['all', 'info', 'warning', 'error'], (lv: string) => {
          Text(lv)
            .fontSize(12)
            .fontColor(lv === this.level ? $r('app.color.on_accent') : $r('app.color.primary_text'))
            .backgroundColor(lv === this.level ? $r('app.color.accent') : $r('app.color.surface_secondary'))
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(12)
            .onClick(() => {
              this.level = lv;
            })
        }, (lv: string) => lv)
        Blank()
        Button('清空')
          .height(28).fontSize(11)
          .backgroundColor($r('app.color.surface_secondary')).fontColor($r('app.color.primary_text'))
          .onClick(() => {
            this.store.logs = [];
            this.store.notify();
          })
      }.width('100%').padding({ left: 16, right: 16, top: 10 })

      if (this.filtered().length === 0) {
        Text('暂无日志（内核连接并输出日志后显示）')
          .fontSize(13).fontColor($r('app.color.secondary_text')).padding({ left: 16, right: 16 }).width('100%')
      }
      List({ space: 4 }) {
        ForEach(this.filtered(), (item: LogItem, index: number) => {
          ListItem() {
            Text('[' + formatTime(item.time) + '] [' + item.level + '] ' + item.message)
              .fontSize(11)
              .fontColor(this.levelColor(item))
              .width('100%')
              .padding(8)
              .backgroundColor($r('app.color.card'))
              .borderRadius(8)
          }
        }, (item: LogItem, index: number) => index.toString() + item.time.toString())
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: 16, right: 16, bottom: 16 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.window_background'))
  }
}
