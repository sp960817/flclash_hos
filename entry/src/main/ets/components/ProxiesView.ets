import { AppStore } from '../services/AppStore';
import { ProxyGroup, ProxyNode } from '../services/Models';

@Component
export struct ProxiesView {
  @State groups: ProxyGroup[] = [];
  @State activeGroup: string = '';
  @State coreConnected: boolean = false;
  @State testing: string = '';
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
    this.groups = this.store.groups.slice();
    if (this.store.selectedGroupName !== '') {
      this.activeGroup = this.store.selectedGroupName;
    } else if (this.groups.length > 0 && this.activeGroup === '') {
      this.activeGroup = this.groups[0].name;
    }
    this.coreConnected = this.store.coreState === 'connected';
  }

  private currentGroup(): ProxyGroup | null {
    for (const g of this.groups) {
      if (g.name === this.activeGroup) {
        return g;
      }
    }
    return this.groups.length > 0 ? this.groups[0] : null;
  }

  private async select(group: ProxyGroup, node: ProxyNode): Promise<void> {
    this.message = '';
    if (!this.store.core.isConnected()) {
      this.message = '内核未连接';
      return;
    }
    try {
      await this.store.core.selectProxy(group.name, node.name);
    } catch (err) {
      this.message = err instanceof Error ? err.message : '切换失败';
    }
  }

  private async testDelay(node: ProxyNode): Promise<void> {
    if (!this.store.core.isConnected()) {
      this.message = '内核未连接';
      return;
    }
    this.testing = node.name;
    try {
      const delay = await this.store.core.delayTest(node.name);
      this.message = delay > 0 ? node.name + ' 延迟 ' + delay.toString() + ' ms' : node.name + ' 测试超时';
    } catch (err) {
      this.message = err instanceof Error ? err.message : '测试失败';
    }
    this.testing = '';
  }

  private delayLabel(node: ProxyNode): string {
    if (this.testing === node.name) {
      return '测试中…';
    }
    if (node.delay !== undefined && node.delay > 0) {
      return node.delay.toString() + ' ms';
    }
    if (node.alive === false) {
      return '超时';
    }
    return '--';
  }

  private delayColor(node: ProxyNode): ResourceColor {
    if (node.delay !== undefined && node.delay > 0) {
      return node.delay < 200 ? $r('app.color.connected') : $r('app.color.warning');
    }
    return $r('app.color.secondary_text');
  }

  build() {
    Column() {
      if (!this.coreConnected) {
        Text('内核未连接：代理列表将在内核启动并应用配置后显示')
          .fontSize(13).fontColor($r('app.color.secondary_text'))
          .padding(16).width('100%')
      }
      if (this.groups.length > 0) {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.groups, (g: ProxyGroup) => {
              Text(g.name)
                .fontSize(13)
                .fontColor(g.name === this.activeGroup ? $r('app.color.on_accent') : $r('app.color.primary_text'))
                .backgroundColor(g.name === this.activeGroup ? $r('app.color.accent') : $r('app.color.surface_secondary'))
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(14)
                .onClick(() => {
                  this.activeGroup = g.name;
                  this.store.selectedGroupName = g.name;
                })
            }, (g: ProxyGroup) => g.name)
          }.padding({ left: 16, right: 16, top: 10, bottom: 6 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }
      if (this.message !== '') {
        Text(this.message).fontSize(12).fontColor($r('app.color.accent')).padding({ left: 16, right: 16, top: 4, bottom: 4 }).width('100%')
      }
      if (this.groups.length === 0) {
        Column({ space: 8 }) {
          Text('暂无代理组').fontSize(16).fontColor($r('app.color.primary_text'))
          Text('在「配置」中导入并应用订阅后，这里会显示策略组与节点').fontSize(12).fontColor($r('app.color.secondary_text'))
        }.width('100%').padding(32).alignItems(HorizontalAlign.Center)
      } else if (this.currentGroup() !== null) {
        List({ space: 8 }) {
          ForEach((this.currentGroup() as ProxyGroup).nodes, (node: ProxyNode) => {
            ListItem() {
              Row({ space: 10 }) {
                Column({ space: 4 }) {
                  Text(node.name).fontSize(15).fontColor($r('app.color.primary_text'))
                  Text(node.type).fontSize(11).fontColor($r('app.color.secondary_text'))
                }.alignItems(HorizontalAlign.Start).layoutWeight(1)
                Text(this.delayLabel(node)).fontSize(12).fontColor(this.delayColor(node))
                if (node.name === (this.currentGroup() as ProxyGroup).now) {
                  Text('已选').fontSize(11).fontColor($r('app.color.connected'))
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .backgroundColor($r('app.color.connected_surface')).borderRadius(6)
                }
                Button('测速')
                  .fontSize(11).height(28).backgroundColor($r('app.color.surface_secondary'))
                  .fontColor($r('app.color.primary_text'))
                  .onClick(() => {
                    this.testDelay(node);
                  })
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.card'))
              .borderRadius(12)
              .onClick(() => {
                this.select(this.currentGroup() as ProxyGroup, node);
              })
            }
          }, (node: ProxyNode) => node.name)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 16, right: 16, top: 6, bottom: 16 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.window_background'))
  }
}
