import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { AppStore } from '../../services/AppStore';
import { locationKeepAlive } from '../../services/LocationKeepAlive';
import { VpnDiagnostics, VpnRecord } from '../../services/VpnDiagnostics';
import { K, Strings } from '../../services/Strings';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { BottomSheet } from '../common/Sheet';
import { SettingsDivider, SettingsLinkRow, SettingsSection, SettingsToggleRow } from './SettingsKit';

const PAGE = 24;

@Component
export struct VpnHealthSection {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @StorageProp('locationKeepAlive') keepAlive: boolean = false;
  @StorageProp('locationKeepAliveStatus') keepStatus: string = '';
  @StorageProp('keepRetrySeconds') retry: number = 0;
  @StorageProp('keepPermissionGranted') granted: boolean = false;
  @StorageProp('keepLocationEnabled') location: boolean = false;
  @State help: boolean = false;
  @State visible: boolean = false;
  @State eventsOnly: boolean = false;
  @State page: number = 0;
  @State rows: VpnRecord[] = [];
  @State live: string = '';
  private snapshot: VpnRecord[] = [];
  private generation = 0;

  aboutToDisappear(): void {
    this.generation++;
  }

  private async settings(target: string): Promise<void> {
    this.help = false;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (target === 'location' && !this.location) {
        await abilityAccessCtrl.createAtManager().requestGlobalSwitch(ctx, abilityAccessCtrl.SwitchType.LOCATION);
        locationKeepAlive.refreshAccess();
        return;
      }
      if (target === 'permission' && this.keepAlive && !this.granted) {
        await abilityAccessCtrl.createAtManager().requestPermissionOnSetting(ctx, ['ohos.permission.APPROXIMATELY_LOCATION']);
        locationKeepAlive.refreshAccess();
        return;
      }
      await ctx.startAbility({
        bundleName: 'com.huawei.hmos.settings',
        abilityName: 'com.huawei.hmos.settings.MainAbility',
        uri: target === 'battery' ? 'battery' : (target === 'location' ? 'location_manager' : 'application_info_entry'),
        parameters: { pushParams: ctx.applicationInfo.name }
      });
    } catch {
      this.help = true;
      try {
        this.getUIContext().getPromptAction().showToast({ message: Strings.t(K.vpnSettingsHelp), duration: 3000 });
      } catch {
        // Manual directions also remain visible in the section footer.
      }
    }
  }

  private status(): string {
    if (!this.keepAlive) {
      return Strings.t(K.disabled);
    }
    const state = Strings.t(this.keepStatus || K.keepAliveWaiting);
    return this.retry > 0 ? state + ' · ' + Strings.t(K.keepRetry, [this.retry]) : state;
  }

  private selectRows(events: boolean): void {
    this.eventsOnly = events;
    this.page = 0;
    this.rows = events ? this.snapshot.filter((r: VpnRecord) =>
      r.event !== 'tunSample' && r.event !== 'protectTotal' && r.event !== 'fdSample' &&
      r.event !== 'fdKinds' && r.event !== 'fdTcp') : this.snapshot;
  }

  private async refresh(): Promise<void> {
    const generation = ++this.generation;
    this.snapshot = VpnDiagnostics.recent();
    this.selectRows(this.eventsOnly);
    const store = AppStore.get();
    const key = store.vpnSessionKey;
    if (!store.tunReady) {
      this.live = Strings.t(K.keepAliveWaiting);
      return;
    }
    this.live = '…';
    const stats = await store.fetchStats('detail');
    if (generation !== this.generation) {
      return;
    }
    const t = stats.tun;
    this.live = t && store.tunReady && store.vpnSessionKey === key ?
      Strings.t(K.diag_tunSample, [t.rxPackets, t.rxDropped, t.txErrors, t.tcpActive, t.udpReplies]) :
      Strings.t(K.diag_sampleFailed);
  }

  @Builder
  diagnostics() {
    Column({ space: 10 }) {
      Text(Strings.t(K.vpnDiagHint))
        .fontSize(this.theme.scaled(14))
        .fontColor(this.theme.colors.onSurfaceVariant)
      Text(Strings.t(K.vpnLive) + ' · ' + this.live)
        .fontSize(this.theme.scaled(15))
        .fontColor(this.theme.colors.onSurface)
      Button(Strings.t(K.vpnRefresh)).onClick(() => this.refresh())
      SettingsToggleRow({
        title: Strings.t(K.vpnEventsOnly), isOn: this.eventsOnly,
        onToggle: (v: boolean) => this.selectRows(v)
      })
      if (this.rows.length === 0) {
        Text(Strings.t(K.noData)).fontColor(this.theme.colors.onSurfaceVariant)
      } else {
        Row({ space: 8 }) {
          Button(Strings.t(K.vpnNewer)).enabled(this.page > 0)
            .onClick(() => { this.page--; })
          Text((this.page + 1).toString() + '/' + Math.ceil(this.rows.length / PAGE).toString())
            .fontColor(this.theme.colors.onSurface)
          Button(Strings.t(K.vpnOlder)).enabled((this.page + 1) * PAGE < this.rows.length)
            .onClick(() => { this.page++; })
        }
        ForEach(this.rows.slice(this.page * PAGE, (this.page + 1) * PAGE), (r: VpnRecord) => {
          Column({ space: 4 }) {
            Text(new Date(r.time).toLocaleString() + (r.id > 0 ? '  #' + r.id.toString() : ''))
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.onSurfaceVariant)
            Text(Strings.t('diag_' + r.event, r.values))
              .fontSize(this.theme.scaled(15))
              .fontColor(this.theme.colors.onSurface)
          }.width('100%').alignItems(HorizontalAlign.Start)
          Divider()
        })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      SettingsSection({
        title: Strings.t(K.vpnBackground),
        footer: Strings.t(K.keepAliveHint) + '\n' + Strings.t(K.vpnPowerHint) + (this.help ? '\n' + Strings.t(K.vpnSettingsHelp) : '')
      }) {
        Column() {
          SettingsToggleRow({
            title: Strings.t(K.keepAliveTitle), subtitle: this.status(),
            isOn: this.keepAlive, onToggle: (v: boolean) => { locationKeepAlive.toggle(v); }
          })
          SettingsDivider()
          SettingsLinkRow({
            title: Strings.t(K.vpnApprox), subtitle: Strings.t(this.granted ? K.vpnAllowed : K.vpnDenied),
            onTap: () => { this.settings('permission'); }
          })
          SettingsDivider()
          SettingsLinkRow({
            title: Strings.t(K.vpnLocation), subtitle: Strings.t(this.location ? K.enabled : K.disabled),
            onTap: () => { this.settings('location'); }
          })
          SettingsDivider()
          SettingsLinkRow({ title: Strings.t(K.vpnBattery), onTap: () => { this.settings('battery'); } })
          SettingsDivider()
          SettingsLinkRow({
            title: Strings.t(K.vpnDiagnostics),
            onTap: () => {
              this.refresh();
              this.visible = true;
            }
          })
        }.width('100%')
      }
      BottomSheet({ visible: $visible, title: Strings.t(K.vpnDiagnostics) }) {
        this.diagnostics()
      }
    }.width('100%')
  }
}
