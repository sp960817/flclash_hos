import { OnDemand, ON_DEMAND_PREF } from '../../services/OnDemand';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { SettingsStore } from '../../services/SettingsStore';
import { SettingsSection, SettingsToggleRow } from './SettingsKit';

const ACTIONS: string[] = ['manual', 'run', 'pause'];

@Component
export struct OnDemandPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State onDemandOn: boolean = false;

  aboutToAppear(): void {
    this.onDemandOn = SettingsStore.get().getBoolean(ON_DEMAND_PREF, false);
  }

  @StorageProp('demandError') error: string = '';

  private options(): SelectOption[] {
    return Strings.current() === 'zh' ? [{ value: '不改变' }, { value: '运行' }, { value: '暂停' }] :
      [{ value: 'Keep current' }, { value: 'Run' }, { value: 'Pause' }];
  }

  @Builder
  network(kind: string, title: string) {
    Row({ space: 12 }) {
      Text(title).layoutWeight(1).fontColor(this.theme.colors.onSurface)
      Select(this.options())
        .selected(ACTIONS.indexOf(SettingsStore.get().getString(ON_DEMAND_PREF + '.' + kind, 'manual')))
        .onSelect((index: number) => {
          SettingsStore.get().setString(ON_DEMAND_PREF + '.' + kind, ACTIONS[index]);
          OnDemand.changed();
        })
    }.padding(16).width('100%')
  }

  build() {
    Scroll() {
      Column() {
        SettingsSection({
          title: Strings.t(K.onDemand),
          footer: Strings.current() === 'zh' ? '应用在前台时，根据默认物理网络启动或停止 VPN。暂停后流量将不再通过 VPN。' :
            'Applies to the default physical network while this app is in the foreground. Pause stops the VPN.'
        }) {
          Column() {
            SettingsToggleRow({
              title: Strings.t(K.onDemand),
              isOn: this.onDemandOn,
              onToggle: (v: boolean) => {
                this.onDemandOn = v;
                SettingsStore.get().setBoolean(ON_DEMAND_PREF, v);
                OnDemand.changed();
              }
            })
            this.network('wifi', 'Wi-Fi')
            this.network('mobile', Strings.current() === 'zh' ? '移动网络' : 'Cellular')
            this.network('ethernet', Strings.current() === 'zh' ? '以太网' : 'Ethernet')
          }.width('100%')
        }
        if (this.error !== '') {
          Text(this.error).fontColor(this.theme.colors.error)
        }
      }.width('100%').padding(16)
    }.align(Alignment.Top).height('100%')
  }
}
