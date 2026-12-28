/**
 * On-demand page (S9) — FlClash `views/config/on_demand.dart` is a
 * macOS/Windows/iOS concept (start the VPN when a network appears, with
 * SSID rules). HarmonyOS NEXT has no public on-demand VPN trigger for
 * VpnExtensionAbility: the VPN is started by the user (VpnManager.start) or
 * the system VPN settings. This page keeps the FlClash preference shape
 * (enable + note) as a local-only record and says so honestly.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { SettingsStore } from '../../services/SettingsStore';
import { SettingsSection, SettingsToggleRow } from './SettingsKit';

const ON_DEMAND_PREF: string = 'settings.onDemand';

@Component
export struct OnDemandPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State onDemandOn: boolean = false;

  aboutToAppear(): void {
    this.onDemandOn = SettingsStore.get().getBoolean(ON_DEMAND_PREF, false);
  }

  build() {
    Scroll() {
      Column() {
        SettingsSection({
          title: Strings.t(K.onDemand),
          footer: 'local · not supported by VpnExtensionAbility'
        }) {
          Column() {
            SettingsToggleRow({
              title: Strings.t(K.onDemand),
              subtitle: 'saved locally only — HarmonyOS starts the VPN from the app',
              isOn: this.onDemandOn,
              onToggle: (v: boolean) => {
                this.onDemandOn = v;
                SettingsStore.get().setBoolean(ON_DEMAND_PREF, v);
              }
            })
          }
          .width('100%')
        }

        SettingsSection() {
          Column({ space: 4 }) {
            Text('Not ported from FlClash on-demand')
              .fontSize(this.theme.scaled(17))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .lineHeight(this.theme.scaled(22))
            Text('SSID / network rules, "connect on demand" triggers and the per-network switch have no HarmonyOS equivalent for a VpnExtensionAbility. The value is kept so a backup/restore round-trips.')
              .fontSize(this.theme.scaled(15))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .lineHeight(this.theme.scaled(20))
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 2, bottom: 28 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .backgroundColor(this.theme.colors.background)
  }
}
