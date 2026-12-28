import { AppStore } from '../services/AppStore';
import { VpnManager } from '../services/VpnManager';
import { CoreStats, ProfileItem, ProxyNode, formatBytes, formatSpeed } from '../services/Models';
import { findSelectedNode } from '../services/ConcordCore';

@Component
export struct DashboardView {
  @State coreState: string = 'disconnected';
  @State coreDetail: string = '';
  @State vpnActive: boolean = false;
  @State selectedProfile: string = '未选择配置';
  @State currentNode: string = '未选择节点';
  @State nodeDelay: number = -1;
  @State upSpeed: number = 0;
  @State downSpeed: number = 0;
  @State upHistory: number[] = [];
  @State downHistory: number[] = [];
  @State connections: number = 0;
  @State memoryBytes: number = 0;
  @State uptimeMs: number = 0;
  @State busy: boolean = false;
  @State errorText: string = '';
  @State bridgeLabel: string = '';
  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.unsub = this.store.subscribe(() => {
      this.sync();
    });
    this.bridgeLabel = this.store.core.nativeVersion();
    this.sync();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  sync(): void {
    this.coreState = this.store.coreState;
    this.coreDetail = this.store.coreDetail;
    this.vpnActive = this.store.vpnActive;
    const p = this.store.profiles.find((it: ProfileItem) => it.id === this.store.selectedProfileId);
    this.selectedProfile = p !== undefined ? p.name : '未选择配置';
    const node: ProxyNode | null = findSelectedNode(this.store.groups);
    this.currentNode = node !== null ? node.name : '未选择节点';
    this.nodeDelay = node !== null && node.delay !== undefined ? node.delay : -1;
    this.upSpeed = this.store.traffic.up;
    this.downSpeed = this.store.traffic.down;
    this.upHistory = this.store.trafficHistoryUp.slice();
    this.downHistory = this.store.trafficHistoryDown.slice();
    this.connections = this.store.connections.length;
  }

  private maxOf(values: number[]): number {
    let max = 1;
    for (const v of values) {
      if (v > max) {
        max = v;
      }
    }
    return max;
  }

  private async refreshStats(): Promise<void> {
    const stats: CoreStats = await this.store.core.stats();
    this.memoryBytes = stats.memoryBytes !== undefined ? stats.memoryBytes : 0;
    this.uptimeMs = stats.uptimeMs !== undefined ? stats.uptimeMs : 0;
    this.sync();
  }

  private async toggleVpn(): Promise<void> {
    this.busy = true;
    this.errorText = '';
    try {
      if (this.store.vpnActive) {
        await VpnManager.stop();
        this.store.vpnActive = false;
      } else {
        await VpnManager.start();
        this.store.vpnActive = true;
      }
    } catch (err) {
      this.errorText = err instanceof Error ? err.message : String(err);
    }
    this.busy = false;
    this.store.notify();
  }

  private stateLabel(): string {
    if (this.coreState === 'connected') {
      return '内核已连接';
    }
    if (this.coreState === 'connecting') {
      return '内核启动中…';
    }
    if (this.coreState === 'error') {
      return '内核不可用';
    }
    return '内核未连接';
  }

  private stateColor(): ResourceColor {
    if (this.coreState === 'connected') {
      return $r('app.color.connected');
    }
    if (this.coreState === 'error') {
      return $r('app.color.error_text');
    }
    return $r('app.color.secondary_text');
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        // --- status card ---
        Column({ space: 10 }) {
          Row() {
            Text('FlClash').fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.primary_text'))
            Blank()
            Text(this.stateLabel())
              .fontSize(13)
              .fontColor(this.stateColor())
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .backgroundColor($r('app.color.surface_secondary'))
              .borderRadius(10)
          }.width('100%')

          Text(this.coreState === 'connected' ? this.coreDetail : (this.coreDetail === '' ? '等待内核…' : this.coreDetail))
            .fontSize(12)
            .fontColor($r('app.color.secondary_text'))
            .width('100%')

          Row({ space: 10 }) {
            Button(this.vpnActive ? '断开 VPN' : '连接 VPN')
              .type(ButtonType.Capsule)
              .backgroundColor(this.vpnActive ? $r('app.color.error_text') : $r('app.color.accent'))
              .fontColor($r('app.color.on_accent'))
              .height(44)
              .layoutWeight(1)
              .enabled(!this.busy)
              .onClick(() => {
                this.toggleVpn();
              })
            Button('刷新内核')
              .type(ButtonType.Capsule)
              .backgroundColor($r('app.color.surface_secondary'))
              .fontColor($r('app.color.primary_text'))
              .height(44)
              .onClick(() => {
                this.store.refreshAll();
                this.refreshStats();
              })
          }.width('100%')

          if (this.errorText !== '') {
            Text(this.errorText).fontSize(12).fontColor($r('app.color.error_text')).width('100%')
          }
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.card'))
        .borderRadius(16)

        // --- traffic card ---
        Column({ space: 10 }) {
          Text('实时流量').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.primary_text')).width('100%')
          Row() {
            Column({ space: 2 }) {
              Text('上传').fontSize(12).fontColor($r('app.color.secondary_text'))
              Text(formatSpeed(this.upSpeed)).fontSize(18).fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.accent'))
            }.alignItems(HorizontalAlign.Start)
            Blank()
            Column({ space: 2 }) {
              Text('下载').fontSize(12).fontColor($r('app.color.secondary_text'))
              Text(formatSpeed(this.downSpeed)).fontSize(18).fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.connected'))
            }.alignItems(HorizontalAlign.End)
          }.width('100%')

          Row({ space: 2 }) {
            ForEach(this.upHistory, (v: number, i: number) => {
              Rect().width(4).height(Math.max(2, v / this.maxOf(this.upHistory) * 36)).fill($r('app.color.accent')).radius(1)
            }, (v: number, i: number) => 'u' + i.toString())
            ForEach(this.downHistory, (v: number, i: number) => {
              Rect().width(4).height(Math.max(2, v / this.maxOf(this.downHistory) * 36)).fill($r('app.color.connected')).radius(1)
            }, (v: number, i: number) => 'd' + i.toString())
          }.width('100%').height(40).alignItems(VerticalAlign.Bottom)

          Row() {
            Text('活跃连接 ' + this.connections.toString())
              .fontSize(12).fontColor($r('app.color.secondary_text'))
            Blank()
            Text('内存 ' + formatBytes(this.memoryBytes))
              .fontSize(12).fontColor($r('app.color.secondary_text'))
          }.width('100%')
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.card'))
        .borderRadius(16)

        // --- current profile / node ---
        Column({ space: 8 }) {
          Text('当前状态').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.primary_text')).width('100%')
          Row() {
            Text('配置').fontSize(13).fontColor($r('app.color.secondary_text'))
            Blank()
            Text(this.selectedProfile).fontSize(14).fontColor($r('app.color.primary_text'))
          }.width('100%')
          Divider().color($r('app.color.divider'))
          Row() {
            Text('节点').fontSize(13).fontColor($r('app.color.secondary_text'))
            Blank()
            Text(this.currentNode).fontSize(14).fontColor($r('app.color.primary_text'))
          }.width('100%')
          Divider().color($r('app.color.divider'))
          Row() {
            Text('延迟').fontSize(13).fontColor($r('app.color.secondary_text'))
            Blank()
            Text(this.nodeDelay > 0 ? this.nodeDelay.toString() + ' ms' : '--')
              .fontSize(14).fontColor($r('app.color.primary_text'))
          }.width('100%')
          Divider().color($r('app.color.divider'))
          Row() {
            Text('核心桥接').fontSize(13).fontColor($r('app.color.secondary_text'))
            Blank()
            Text(this.bridgeLabel).fontSize(12).fontColor($r('app.color.secondary_text'))
          }.width('100%')
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.card'))
        .borderRadius(16)

        Text('FlClash for HarmonyOS 0.9.7 · Concord core')
          .fontSize(11).fontColor($r('app.color.secondary_text')).width('100%').textAlign(TextAlign.Center)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.window_background'))
    .align(Alignment.Top)
  }
}
