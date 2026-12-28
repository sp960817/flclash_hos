import { AppStore } from '../services/AppStore';
import { ConnectionItem, formatBytes } from '../services/Models';

@Component
export struct ConnectionsView {
  @State connections: ConnectionItem[] = [];
  @State coreConnected: boolean = false;
  @State message: string = '';
  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.unsub = this.store.subscribe(() => {
      this.sync();
    });
    this.sync();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  sync(): void {
    this.connections = this.store.connections.slice();
    this.coreConnected = this.store.coreState === 'connected';
  }

  private async closeOne(item: ConnectionItem): Promise<void> {
    const idNum = Number(item.id);
    if (!isFinite(idNum) || item.id === '') {
      this.message = '连接缺少数字 id，无法关闭';
      return;
    }
    try {
      await this.store.core.closeConnections([idNum]);
      this.store.connections = this.store.connections.filter((c: ConnectionItem) => c.id !== item.id);
      this.store.notify();
    } catch (err) {
      this.message = err instanceof Error ? err.message : '关闭失败';
    }
  }

  private async closeAll(): Promise<void> {
    try {
      await this.store.core.closeAllConnections();
      this.store.connections = [];
      this.store.notify();
    } catch (err) {
      this.message = err instanceof Error ? err.message : '关闭全部失败';
    }
  }

  private totalDown(): number {
    let sum = 0;
    for (const c of this.connections) {
      sum += c.download;
    }
    return sum;
  }

  build() {
    Column({ space: 8 }) {
      Row() {
        Text('活跃连接 ' + this.connections.length.toString() + ' · 累计下载 ' + formatBytes(this.totalDown()))
          .fontSize(12).fontColor($r('app.color.secondary_text')).layoutWeight(1)
        Button('全部关闭')
          .height(30).fontSize(12)
          .backgroundColor($r('app.color.surface_secondary')).fontColor($r('app.color.error_text'))
          .enabled(this.connections.length > 0)
          .onClick(() => {
            this.closeAll();
          })
      }.width('100%').padding({ left: 16, right: 16, top: 10 })

      if (!this.coreConnected) {
        Text('内核未连接：连接列表不可用')
          .fontSize(13).fontColor($r('app.color.secondary_text')).padding({ left: 16, right: 16 }).width('100%')
      } else if (this.connections.length === 0) {
        Text('暂无活跃连接')
          .fontSize(13).fontColor($r('app.color.secondary_text')).padding({ left: 16, right: 16, top: 8 }).width('100%')
      }
      if (this.message !== '') {
        Text(this.message).fontSize(12).fontColor($r('app.color.error_text')).padding({ left: 16, right: 16 }).width('100%')
      }
      List({ space: 6 }) {
        ForEach(this.connections, (item: ConnectionItem) => {
          ListItem() {
            Row({ space: 8 }) {
              Column({ space: 3 }) {
                Text(item.host + (item.destinationPort !== '' ? ':' + item.destinationPort : ''))
                  .fontSize(14).fontColor($r('app.color.primary_text'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(item.network + ' · ' + item.type + ' · ' + item.rule + (item.rulePayload !== '' ? ' · ' + item.rulePayload : ''))
                  .fontSize(11).fontColor($r('app.color.secondary_text'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text('↑ ' + formatBytes(item.upload) + '  ↓ ' + formatBytes(item.download) +
                  (item.proxyName !== undefined && item.proxyName !== '' ? '  · ' + item.proxyName : ''))
                  .fontSize(11).fontColor($r('app.color.secondary_text'))
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              Button('关闭')
                .height(28).fontSize(11)
                .backgroundColor($r('app.color.surface_secondary')).fontColor($r('app.color.error_text'))
                .onClick(() => {
                  this.closeOne(item);
                })
            }
            .width('100%')
            .padding(10)
            .backgroundColor($r('app.color.card'))
            .borderRadius(10)
          }
        }, (item: ConnectionItem) => item.id)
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
