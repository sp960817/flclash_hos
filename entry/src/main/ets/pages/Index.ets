import { AppStore } from '../services/AppStore';
import { DashboardView } from '../components/DashboardView';
import { ProxiesView } from '../components/ProxiesView';
import { ProfilesView } from '../components/ProfilesView';
import { RulesView } from '../components/RulesView';
import { ConnectionsView } from '../components/ConnectionsView';
import { LogsView } from '../components/LogsView';
import { SettingsView } from '../components/SettingsView';

interface NavTab {
  label: string;
  key: string;
}

@Entry
@Component
struct Index {
  @State tab: string = 'dashboard';
  @State coreState: string = 'disconnected';
  @State vpnActive: boolean = false;
  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;
  private tabs: NavTab[] = [
    { label: '概览', key: 'dashboard' },
    { label: '代理', key: 'proxies' },
    { label: '配置', key: 'profiles' },
    { label: '规则', key: 'rules' },
    { label: '连接', key: 'connections' },
    { label: '日志', key: 'logs' },
    { label: '设置', key: 'settings' }
  ];

  aboutToAppear(): void {
    this.unsub = this.store.subscribe(() => {
      this.coreState = this.store.coreState;
      this.vpnActive = this.store.vpnActive;
    });
    this.coreState = this.store.coreState;
    this.vpnActive = this.store.vpnActive;
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  build() {
    Column() {
      // Top tab strip (FlClash's pages: Dashboard, Proxies, Profiles, Rules,
      // Connections, Logs, Settings)
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.tabs, (item: NavTab) => {
            Text(item.label)
              .fontSize(14)
              .fontWeight(item.key === this.tab ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(item.key === this.tab ? $r('app.color.accent') : $r('app.color.secondary_text'))
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .borderRadius(12)
              .backgroundColor(item.key === this.tab ? $r('app.color.accent_surface') : Color.Transparent)
              .onClick(() => {
                this.tab = item.key;
              })
          }, (item: NavTab) => item.key)
        }
        .padding({ left: 12, right: 12, top: 8, bottom: 6 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .backgroundColor($r('app.color.card'))

      // Body
      if (this.tab === 'dashboard') {
        DashboardView()
      } else if (this.tab === 'proxies') {
        ProxiesView()
      } else if (this.tab === 'profiles') {
        ProfilesView()
      } else if (this.tab === 'rules') {
        RulesView()
      } else if (this.tab === 'connections') {
        ConnectionsView()
      } else if (this.tab === 'logs') {
        LogsView()
      } else {
        SettingsView()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.window_background'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
