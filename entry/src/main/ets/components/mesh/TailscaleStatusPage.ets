/**
 * Tailscale status sub-page (route 'tailscale_status') — the full-screen form
 * of FlClash `TailnetView` (tailscale_status.dart): phase prompt, sign-in
 * link / copy, connected summary, exit node chooser, this device, device
 * list with per-peer details and mesh.ping. The body is TailscaleStatusPanel,
 * shared with the Status row of TailscalePage.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { MeshState } from '../../services/state/MeshState';
import { TailscaleStatusPanel } from './TailscaleStatusPanel';

@Component
export struct TailscaleStatusPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();

  aboutToAppear(): void {
    const mesh: MeshState = MeshState.ensure();
    mesh.refresh();
  }

  build() {
    Scroll() {
      Column() {
        TailscaleStatusPanel()
        Blank().height(24)
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 24 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .backgroundColor(this.theme.colors.background)
  }
}
