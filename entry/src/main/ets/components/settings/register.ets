import { LookupPage } from './LookupPage';
/**
 * WS2 route registration — Settings & config pages.
 *
 * The integration thread calls `registerWs2Pages()` once (from
 * pages/SubPages.ets, after registerBuiltInPages()). It registers the WS2
 * routes in SubPageRegistry; every WS2 route is mounted through the shared
 * `ws2HostBuilder` (Ws2PageHost: local nested stack + Ws2Nav handler) so pages
 * can push each other (General → Port / Hosts / User agents / On-demand /
 * override editors).
 *
 * Routes:
 *   general          GeneralPage        (S2)
 *   tun              TunPage            (S3: config.patch tun + local TUN + link)
 *   tun_override     OverridePage tun   (S3: TunOverrideKey 14 keys)
 *   dns              OverridePage dns   (S4: DnsOverrideKey 31 keys)
 *   sniffer          OverridePage sniffer (S5: 11 keys)
 *   ntp              OverridePage ntp   (S6: 6 keys)
 *   hosts            HostsPage          (S7)
 *   user_agents      UserAgentsPage     (S8)
 *   port             PortPage           (S2 port overrides: mixedPort)
 *   ondemand         OnDemandPage       (S9 local-only)
 *   general_override OverridePage general (S2 core override keys)
 *
 * Idempotent: calling it twice re-registers the same entries.
 */
import { SubPageArg, SubPageRegistry } from '../../services/SubPageRegistry';
import { AppStore } from '../../services/AppStore';
import { K } from '../../services/Strings';
import { Ws2Bodies, Ws2PageHost } from './Ws2Nav';
import { GeneralPage } from './GeneralPage';
import { TunPage } from './TunPage';
import { OverridePage } from './OverridePage';
import { HostsPage } from './HostsPage';
import { UserAgentsPage } from './UserAgentsPage';
import { PortPage } from './PortPage';
import { OnDemandPage } from './OnDemandPage';

// ---- direct page bodies (Ws2Bodies) ------------------------------------------

@Builder
export function generalBody(arg: SubPageArg) {
  GeneralPage({ profileId: arg.param })
}

@Builder
export function tunBody(arg: SubPageArg) {
  TunPage({ profileId: arg.param })
}

@Builder
export function tunOverrideBody(arg: SubPageArg) {
  OverridePage({ section: 'tun', profileId: arg.param })
}

@Builder
export function lookupBody(_arg: SubPageArg) {
  LookupPage()
}

@Builder
export function dnsBody(arg: SubPageArg) {
  OverridePage({ section: 'dns', profileId: arg.param })
}

@Builder
export function snifferBody(arg: SubPageArg) {
  OverridePage({ section: 'sniffer', profileId: arg.param })
}

@Builder
export function ntpBody(arg: SubPageArg) {
  OverridePage({ section: 'ntp', profileId: arg.param })
}

@Builder
export function hostsBody(arg: SubPageArg) {
  HostsPage({ profileId: arg.param })
}

@Builder
export function userAgentsBody(_arg: SubPageArg) {
  UserAgentsPage()
}

@Builder
export function portBody(_arg: SubPageArg) {
  PortPage()
}

@Builder
export function onDemandBody(_arg: SubPageArg) {
  OnDemandPage()
}

@Builder
export function generalOverrideBody(arg: SubPageArg) {
  OverridePage({ section: 'general', profileId: arg.param })
}

// ---- shared host builder (what SubPageRegistry holds) ------------------------

@Builder
export function ws2HostBuilder(arg: SubPageArg) {
  // INT2: override pages read/write OverrideState keyed by profile id; WS3's
  // RecipeHooks provider queries getOverridePatch(profile.id). A hub push with
  // no param (Tools tab / Settings list) targets the selected profile, not the
  // orphan 'default' bucket.
  Ws2PageHost({
    rootRoute: arg.route,
    param: arg.param !== '' ? arg.param : AppStore.get().selectedProfileId
  })
}

/** Idempotent registration of all WS2 routes. Call once from SubPages.ets. */
export function registerWs2Pages(): void {
  Ws2Bodies.register('general', K.general, wrapBuilder(generalBody));
  Ws2Bodies.register('tun', K.tun, wrapBuilder(tunBody));
  Ws2Bodies.register('tun_override', K.overrideEntries, wrapBuilder(tunOverrideBody));
  // FlClash titles these pages with literal 'DNS' / 'NTP' / 'Hosts' (not l10n
  // keys); Strings.t returns an unknown key verbatim, so pass the literals.
  Ws2Bodies.register('lookup', 'Lookup', wrapBuilder(lookupBody));
  Ws2Bodies.register('dns', 'DNS', wrapBuilder(dnsBody));
  Ws2Bodies.register('sniffer', K.sniffer, wrapBuilder(snifferBody));
  Ws2Bodies.register('ntp', 'NTP', wrapBuilder(ntpBody));
  Ws2Bodies.register('hosts', 'Hosts', wrapBuilder(hostsBody));
  Ws2Bodies.register('user_agents', K.userAgent, wrapBuilder(userAgentsBody));
  Ws2Bodies.register('port', K.port, wrapBuilder(portBody));
  Ws2Bodies.register('ondemand', K.onDemand, wrapBuilder(onDemandBody));
  Ws2Bodies.register('general_override', K.overrideEntries, wrapBuilder(generalOverrideBody));

  const reg: SubPageRegistry = SubPageRegistry.get();
  reg.registerRoute('general', K.general, wrapBuilder(ws2HostBuilder), $r('app.media.ic_settings'));
  reg.registerRoute('tun', K.tun, wrapBuilder(ws2HostBuilder), $r('app.media.ic_resources'));
  reg.registerRoute('tun_override', K.overrideEntries, wrapBuilder(ws2HostBuilder), $r('app.media.ic_resources'));
  reg.registerRoute('lookup', 'Lookup', wrapBuilder(ws2HostBuilder), $r('app.media.ic_requests'));
  reg.registerRoute('dns', 'DNS', wrapBuilder(ws2HostBuilder), $r('app.media.ic_requests'));
  reg.registerRoute('sniffer', K.sniffer, wrapBuilder(ws2HostBuilder), $r('app.media.ic_requests'));
  reg.registerRoute('ntp', 'NTP', wrapBuilder(ws2HostBuilder), $r('app.media.ic_requests'));
  reg.registerRoute('hosts', 'Hosts', wrapBuilder(ws2HostBuilder), $r('app.media.ic_edit'));
  reg.registerRoute('user_agents', K.userAgent, wrapBuilder(ws2HostBuilder), $r('app.media.ic_edit'));
  reg.registerRoute('port', K.port, wrapBuilder(ws2HostBuilder), $r('app.media.ic_settings'));
  reg.registerRoute('ondemand', K.onDemand, wrapBuilder(ws2HostBuilder), $r('app.media.ic_settings'));
  reg.registerRoute('general_override', K.overrideEntries, wrapBuilder(ws2HostBuilder), $r('app.media.ic_edit'));
}
