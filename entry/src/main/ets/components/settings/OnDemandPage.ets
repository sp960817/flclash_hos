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
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { SwitchRow } from '../common/SwitchRow';
import { EmptyState } from '../common/EmptyState';

const ON_DEMAND_PREF: string = 'settings.onDemand';

@Component
export struct OnDemandPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State enabled: boolean = false;

  aboutToAppear(): void {
    this.enabled = SettingsStore.get().getBoolean(ON_DEMAND_PREF, false);
  }

  build() {
    Scroll() {
      Column({ space: 4 }) {
        SectionHeader({ title: Strings.t(K.onDemand), caption: 'local · not supported by VpnExtensionAbility' })
        Card({ inset: 12 }) {
          Column() {
            SwitchRow({
              title: Strings.t(K.onDemand),
              subtitle: 'saved locally only — HarmonyOS starts the VPN from the app',
              isOn: this.enabled,
              onToggle: (v: boolean) => {
                this.enabled = v;
                SettingsStore.get().setBoolean(ON_DEMAND_PREF, v);
              }
            })
          }
          .width('100%')
        }
        Card({ inset: 12, fill: 'container' }) {
          Column({ space: 6 }) {
            Text('Not ported from FlClash on-demand')
              .fontSize(this.theme.scaled(14))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
            Text('SSID / network rules, "connect on demand" triggers and the per-network switch have no HarmonyOS equivalent for a VpnExtensionAbility. The value is kept so a backup/restore round-trips.')
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 6, bottom: 28 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .backgroundColor(this.theme.colors.background)
  }
}
