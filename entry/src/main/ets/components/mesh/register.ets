/**
 * WS8 sub-page registration — mesh / Tailscale.
 *
 * Integration calls `registerWs8Pages()` once from pages/SubPages.ets
 * (append-only block, docs/ARCHITECTURE.md §6.3):
 *
 *   registerWs8Pages();
 *
 * Registers:
 *   'tailscale'         -> TailscalePage        (Tailscale settings form)
 *   'tailscale_status'  -> TailscaleStatusPage  (status, login/logout, devices, ping)
 */
import { SubPageArg, SubPageRegistry } from '../../services/SubPageRegistry';
import { K } from '../../services/Strings';
import { MeshState } from '../../services/state/MeshState';
import { TailscalePage } from './TailscalePage';
import { TailscaleStatusPage } from './TailscaleStatusPage';

@Builder
export function tailscalePageBuilder(_arg: SubPageArg) {
  TailscalePage()
}

@Builder
export function tailscaleStatusPageBuilder(_arg: SubPageArg) {
  TailscaleStatusPage()
}

export function registerWs8Pages(): void {
  MeshState.ensure();
  const reg: SubPageRegistry = SubPageRegistry.get();
  reg.registerRoute('tailscale', K.tailnetSettings, wrapBuilder(tailscalePageBuilder), $r('app.media.ic_tools_tailscale'));
  reg.registerRoute('tailscale_status', K.tailscale, wrapBuilder(tailscaleStatusPageBuilder), $r('app.media.ic_tools_tailscale'));
}
