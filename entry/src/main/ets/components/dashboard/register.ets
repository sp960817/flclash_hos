/**
 * WS6 route registration — called by the integration layer / Shell startup.
 *
 *   dashboard_edit  DashboardEditPage   (also opened in-page by DashboardView)
 *   usage           UsagePage           (replaces the built-in placeholder on the same id)
 *   ip_quality      IpQualityPage       (param = IP address, '' = current outbound IP)
 *
 * Also makes sure the WS6 feature states exist and wires DashboardState's
 * usage hook (UsageBridge) to UsageState.collectNow().
 */
import { SubPageArg, SubPageRegistry } from '../../services/SubPageRegistry';
import { K } from '../../services/Strings';
import { DashboardState, UsageBridge } from '../../services/state/DashboardState';
import { UsageState } from '../../services/state/UsageState';
import { DashboardEditPage } from './DashboardEditPage';
import { IpQualityPage } from './IpQualityPage';
import { usagePageBuilder } from '../usage/UsagePage';

@Builder
export function dashboardEditPageBuilder(_arg: SubPageArg) {
  DashboardEditPage()
}

@Builder
export function ipQualityRoutePageBuilder(arg: SubPageArg) {
  Scroll() {
    Column() {
      IpQualityPage({ ip: arg.param })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 8, bottom: 24 })
  }
  .scrollBar(BarState.Off)
  .width('100%')
  .height('100%')
  .align(Alignment.Top)
}

/** Idempotent: registers the WS6 routes and starts the WS6 feature states. */
export function registerWs6Pages(): void {
  DashboardState.ensure();
  UsageState.ensure();
  UsageBridge.install(() => {
    UsageState.ensure().collectNow();
  });
  const reg: SubPageRegistry = SubPageRegistry.get();
  reg.registerRoute('dashboard_edit', K.edit, wrapBuilder(dashboardEditPageBuilder), $r('app.media.ic_edit'));
  reg.registerRoute('usage', K.trafficUsage, wrapBuilder(usagePageBuilder), $r('app.media.ic_usage'));
  reg.registerRoute('ip_quality', K.outboundIp, wrapBuilder(ipQualityRoutePageBuilder), null);
}
