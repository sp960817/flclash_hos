/**
 * Config models + FlClash override key specs (WS2 Settings & config pages).
 *
 * Sources of truth:
 *  - concord pin c6d556a `schema/api.json` → ConfigPatchParams (21 fields) and
 *    TunPatch (only enable / device / autoRoute are patchable).
 *  - FlClash v0.9.7 `lib/enum/enum.dart` (DnsOverrideKey / SnifferOverrideKey /
 *    NtpOverrideKey / TunOverrideKey / GeneralOverrideKey) and
 *    `lib/models/clash_config.dart` defaults (Dns / Sniffer / Ntp / ProfileTun /
 *    PatchClashConfig).
 *
 * Override keys are stored flat: `<section>.<flclash path>` e.g.
 *   'dns.enable', 'dns.fallback-filter.geoip', 'sniffer.sniff.HTTP',
 *   'ntp.server', 'tun.mtu', 'general.unified-delay'.
 * The Recipe patch entry for a key is `{op:'replace', path:'/<section>/<path>'}`.
 */

export const DEFAULT_MIXED_PORT: number = 7890;
export const DEFAULT_TUN_MTU: number = 9000;
export const MIN_TUN_MTU: number = 1280;
export const MAX_TUN_MTU: number = 65535;
export const DEFAULT_CONGESTION: string = 'cubic';
export const DEFAULT_TUN_UDP_TIMEOUT: number = 300;
export const DEFAULT_DNS_HIJACK: string = 'any:53';
export const DEFAULT_DELAY_TEST_TIMEOUT: number = 8000;
export const DELAY_TEST_TIMEOUT_OPTIONS: number[] = [500, 1000, 2000, 5000, 8000];
export const DEFAULT_TEST_URL: string = 'https://www.gstatic.com/generate_204';
export const DEFAULT_GLOBAL_UA: string = 'clash-verge/v2.4.2';
export const DEFAULT_USER_AGENTS: string[] = ['clash-verge/v2.4.2', 'ClashforWindows/0.19.23'];
export const DEFAULT_TUN_ADDRESS: string = '172.19.0.1';
export const DEFAULT_TUN_DNS: string = '223.5.5.5';
export const CONGESTION_CONTROLLERS: string[] = ['cubic', 'reno', 'bbr'];

/** Section ids (also the route ids of the override pages). */
export const SECTION_GENERAL: string = 'general';
export const SECTION_DNS: string = 'dns';
export const SECTION_SNIFFER: string = 'sniffer';
export const SECTION_NTP: string = 'ntp';
export const SECTION_TUN: string = 'tun';

/** One override key: FlClash OverrideKey (path) + how the form engine edits it. */
export class OverrideKeySpec {
  /** Flat key `<section>.<path>` (e.g. 'dns.fallback-filter.geoip'). */
  key: string = '';
  /** FormField kind: switch | text | number | list | map | segmented | select | nested. */
  kind: string = 'switch';
  /** Literal label (FlClash uses literals for a few keys, e.g. 'Prefer H3'). */
  label: string = '';
  /** K.* key when the label is localized (wins over `label`). */
  labelKey: string = '';
  /** K.* hint key. */
  hintKey: string = '';
  /** Group caption (FlClash `section()` of the key). */
  group: string = '';
  /** segmented/select option values. */
  options: string[] = [];
  /** segmented/select option labels (parallel to `options`). */
  optionLabels: string[] = [];
  numericList: boolean = false;
}

function os_(key: string, kind: string, label: string, labelKey: string = '', hintKey: string = '',
  group: string = ''): OverrideKeySpec {
  const s: OverrideKeySpec = new OverrideKeySpec();
  s.key = key;
  s.kind = kind;
  s.label = label;
  s.labelKey = labelKey;
  s.hintKey = hintKey;
  s.group = group;
  return s;
}

function withChoices(spec: OverrideKeySpec, values: string[], labels: string[]): OverrideKeySpec {
  spec.options = values;
  spec.optionLabels = labels;
  return spec;
}

// ---------------------------------------------------------------------------
// DNS override keys — all 31 entries of FlClash DnsOverrideKey
// ---------------------------------------------------------------------------

export function dnsOverrideSpecs(): OverrideKeySpec[] {
  const gOpt: string = 'options';
  const gFake: string = 'Fake-IP';
  const gNs: string = 'Nameserver';
  const gFb: string = 'Fallback Filter';
  return [
    os_('dns.enable', 'switch', 'status', 'status', '', gOpt),
    os_('dns.listen', 'text', 'Listen', 'listen', '', gOpt),
    os_('dns.listen-routing-mark', 'number', 'Listen Routing Mark', 'listenRoutingMark', 'listenRoutingMarkDesc', gOpt),
    os_('dns.use-hosts', 'switch', 'Use Hosts', 'useHosts', '', gOpt),
    os_('dns.use-system-hosts', 'switch', 'Use System Hosts', 'useSystemHosts', '', gOpt),
    os_('dns.ipv6', 'switch', 'IPv6', '', '', gOpt),
    os_('dns.ipv6-timeout', 'number', 'IPv6 Timeout', 'ipv6Timeout', '', gOpt),
    os_('dns.respect-rules', 'switch', 'Respect Rules', 'respectRules', 'respectRulesDesc', gOpt),
    os_('dns.prefer-h3', 'switch', 'Prefer H3', '', '', gOpt),
    withChoices(os_('dns.cache-algorithm', 'segmented', 'Cache Algorithm', 'cacheAlgorithm', '', gOpt),
      ['lru', 'arc'], ['LRU', 'ARC']),
    os_('dns.cache-max-size', 'number', 'Cache Max Size', 'cacheMaxSize', '', gOpt),
    withChoices(os_('dns.enhanced-mode', 'segmented', 'DNS Mode', 'dnsMode', '', gOpt),
      ['normal', 'fake-ip', 'redir-host'], ['Normal', 'Fake-IP', 'Redir-Host']),
    os_('dns.fake-ip-range', 'text', 'Fake-IP Range', 'fakeipRange', '', gFake),
    os_('dns.fake-ip-range6', 'text', 'Fake-IP Range 6', 'fakeipRange6', '', gFake),
    os_('dns.fake-ip-filter', 'list', 'Fake-IP Filter', 'fakeipFilter', 'fakeipFilterDesc', gFake),
    withChoices(os_('dns.fake-ip-filter-mode', 'segmented', 'Fake-IP Filter Mode', 'fakeipFilterMode', '', gFake),
      ['blacklist', 'whitelist', 'rule'], ['Blacklist', 'Whitelist', 'Rule']),
    os_('dns.fake-ip-ttl', 'number', 'Fake-IP TTL', 'fakeipTtl', '', gFake),
    os_('dns.default-nameserver', 'list', 'Default Nameserver', '', 'defaultNameserverDesc', gNs),
    os_('dns.nameserver-policy', 'map', 'Nameserver Policy', '', 'nameserverPolicyDesc', gNs),
    os_('dns.nameserver', 'list', 'Nameserver', '', 'nameserverDesc', gNs),
    os_('dns.fallback', 'list', 'Fallback', '', '', gNs),
    os_('dns.fallback-lazy-query', 'switch', 'Fallback Lazy Query', '', '', gNs),
    os_('dns.proxy-server-nameserver', 'list', 'Proxy Server Nameserver', '', 'proxyServerNameserverDesc', gNs),
    os_('dns.proxy-server-nameserver-policy', 'map', 'Proxy Server Nameserver Policy', '',
      'proxyServerNameserverPolicyDesc', gNs),
    os_('dns.direct-nameserver', 'list', 'Direct Nameserver', '', 'directNameserverDesc', gNs),
    os_('dns.direct-nameserver-follow-policy', 'switch', 'Direct Nameserver Follow Policy', '', '', gNs),
    os_('dns.fallback-filter.geoip', 'switch', 'GeoIP', '', '', gFb),
    os_('dns.fallback-filter.geoip-code', 'text', 'GeoIP Code', '', '', gFb),
    os_('dns.fallback-filter.geosite', 'list', 'GeoSite', '', 'fallbackFilterGeositeDesc', gFb),
    os_('dns.fallback-filter.ipcidr', 'list', 'IP-CIDR', '', 'fallbackFilterIpcidrDesc', gFb),
    os_('dns.fallback-filter.domain', 'list', 'Domain', 'domain', 'fallbackFilterDomainDesc', gFb)
  ];
}

/** FlClash `Dns` factory defaults (models/clash_config.dart). */
export function dnsDefaults(): Record<string, Object> {
  const d: Record<string, Object> = {};
  d['dns.enable'] = false;
  d['dns.listen'] = '';
  d['dns.listen-routing-mark'] = 0;
  d['dns.use-hosts'] = true;
  d['dns.use-system-hosts'] = true;
  d['dns.ipv6'] = false;
  d['dns.ipv6-timeout'] = 100;
  d['dns.respect-rules'] = false;
  d['dns.prefer-h3'] = false;
  d['dns.cache-algorithm'] = 'lru';
  d['dns.cache-max-size'] = 4096;
  d['dns.enhanced-mode'] = 'redir-host';
  d['dns.fake-ip-range'] = '198.18.0.1/16';
  d['dns.fake-ip-range6'] = '';
  d['dns.fake-ip-filter'] = ['dns.msftncsi.com', 'www.msftncsi.com', 'www.msftconnecttest.com'];
  d['dns.fake-ip-filter-mode'] = 'blacklist';
  d['dns.fake-ip-ttl'] = 1;
  d['dns.default-nameserver'] = ['114.114.114.114', '223.5.5.5', '8.8.8.8', '1.0.0.1'];
  d['dns.nameserver-policy'] = '';
  d['dns.nameserver'] = ['https://doh.pub/dns-query', 'tls://223.5.5.5:853'];
  d['dns.fallback'] = [];
  d['dns.fallback-lazy-query'] = false;
  d['dns.proxy-server-nameserver'] = [];
  d['dns.proxy-server-nameserver-policy'] = '';
  d['dns.direct-nameserver'] = [];
  d['dns.direct-nameserver-follow-policy'] = false;
  d['dns.fallback-filter.geoip'] = false;
  d['dns.fallback-filter.geoip-code'] = '';
  d['dns.fallback-filter.geosite'] = [];
  d['dns.fallback-filter.ipcidr'] = [];
  d['dns.fallback-filter.domain'] = [];
  return d;
}

// ---------------------------------------------------------------------------
// Sniffer override keys — 11 entries (8 flags/lists + 3 sniff protocol groups)
// ---------------------------------------------------------------------------

export function snifferOverrideSpecs(): OverrideKeySpec[] {
  const gOpt: string = 'Options';
  const gProto: string = 'Sniff Protocols';
  return [
    os_('sniffer.enable', 'switch', 'status', 'status', '', gOpt),
    os_('sniffer.override-destination', 'switch', 'Override Destination', 'overrideDestination', '', gOpt),
    os_('sniffer.force-dns-mapping', 'switch', 'Force DNS Mapping', 'forceDnsMapping', '', gOpt),
    os_('sniffer.parse-pure-ip', 'switch', 'Parse Pure IP', 'parsePureIp', '', gOpt),
    os_('sniffer.force-domain', 'list', 'Force Domain', 'forceDomain', 'forceDomainDesc', gOpt),
    os_('sniffer.skip-domain', 'list', 'Skip Domain', 'skipDomain', '', gOpt),
    os_('sniffer.skip-src-address', 'list', 'Skip Src Address', 'skipSrcAddress', '', gOpt),
    os_('sniffer.skip-dst-address', 'list', 'Skip Dst Address', 'skipDstAddress', '', gOpt),
    os_('sniffer.sniff.HTTP', 'nested', 'HTTP', '', '', gProto),
    os_('sniffer.sniff.TLS', 'nested', 'TLS', '', '', gProto),
    os_('sniffer.sniff.QUIC', 'nested', 'QUIC', '', '', gProto)
  ];
}

export function snifferDefaults(): Record<string, Object> {
  const d: Record<string, Object> = {};
  d['sniffer.enable'] = false;
  d['sniffer.override-destination'] = true;
  d['sniffer.force-dns-mapping'] = true;
  d['sniffer.parse-pure-ip'] = true;
  d['sniffer.force-domain'] = [];
  d['sniffer.skip-domain'] = [];
  d['sniffer.skip-src-address'] = [];
  d['sniffer.skip-dst-address'] = [];
  // nested sniff groups: default SnifferConfig {ports: [], override-destination: inherit}
  d['sniffer.sniff.HTTP'] = '';
  d['sniffer.sniff.TLS'] = '';
  d['sniffer.sniff.QUIC'] = '';
  return d;
}

// ---------------------------------------------------------------------------
// NTP override keys — 6 entries
// ---------------------------------------------------------------------------

export function ntpOverrideSpecs(): OverrideKeySpec[] {
  return [
    os_('ntp.enable', 'switch', 'status', 'status', ''),
    os_('ntp.server', 'text', 'Server', 'server', ''),
    os_('ntp.port', 'number', 'Port', 'port', ''),
    os_('ntp.interval', 'number', 'Interval', 'ntpInterval', ''),
    os_('ntp.dialer-proxy', 'text', 'Dialer Proxy', 'dialerProxy', ''),
    os_('ntp.write-to-system', 'switch', 'Write To System', 'writeToSystem', 'writeToSystemDesc')
  ];
}

export function ntpDefaults(): Record<string, Object> {
  const d: Record<string, Object> = {};
  d['ntp.enable'] = false;
  d['ntp.server'] = 'time.apple.com';
  d['ntp.port'] = 123;
  d['ntp.interval'] = 30;
  d['ntp.dialer-proxy'] = '';
  d['ntp.write-to-system'] = false;
  return d;
}

// ---------------------------------------------------------------------------
// TUN profile override keys (FlClash TunOverrideKey / ProfileTun) — 14 entries
// ---------------------------------------------------------------------------

export function tunOverrideSpecs(): OverrideKeySpec[] {
  return [
    os_('tun.mtu', 'number', 'MTU', '', ''),
    withChoices(os_('tun.congestion-controller', 'segmented', 'Congestion Controller', 'congestionController', ''),
      ['cubic', 'reno', 'bbr'], ['CUBIC', 'RENO', 'BBR']),
    os_('tun.strict-route', 'switch', 'Strict Route', 'strictRoute', 'strictRouteDesc'),
    os_('tun.route-address', 'list', 'Route Address', 'routeAddress', ''),
    os_('tun.route-exclude-address', 'list', 'Route Exclude Address', 'routeExcludeAddress', ''),
    os_('tun.dns-hijack', 'list', 'DNS Hijacking', 'dnsHijacking', 'dnsHijackDesc'),
    os_('tun.udp-timeout', 'number', 'UDP Timeout', 'udpTimeout', 'udpTimeoutDesc'),
    os_('tun.disable-icmp-forwarding', 'switch', 'Disable ICMP Forwarding', 'disableIcmpForwarding',
      'disableIcmpForwardingDesc'),
    os_('tun.include-interface', 'list', 'Include Interface', 'includeInterface', 'includeInterfaceDesc'),
    os_('tun.exclude-interface', 'list', 'Exclude Interface', 'excludeInterface', ''),
    os_('tun.include-uid', 'list', 'Include UID', 'includeUid', ''),
    os_('tun.exclude-uid', 'list', 'Exclude UID', 'excludeUid', ''),
    os_('tun.exclude-src-port', 'list', 'Exclude Src Port', 'excludeSrcPort', ''),
    os_('tun.exclude-dst-port', 'list', 'Exclude Dst Port', 'excludeDstPort', '')
  ];
}

export function tunOverrideDefaults(): Record<string, Object> {
  const d: Record<string, Object> = {};
  d['tun.mtu'] = DEFAULT_TUN_MTU;
  d['tun.congestion-controller'] = DEFAULT_CONGESTION;
  d['tun.strict-route'] = false;
  d['tun.route-address'] = [];
  d['tun.route-exclude-address'] = [];
  d['tun.dns-hijack'] = [DEFAULT_DNS_HIJACK];
  d['tun.udp-timeout'] = DEFAULT_TUN_UDP_TIMEOUT;
  d['tun.disable-icmp-forwarding'] = false;
  d['tun.include-interface'] = [];
  d['tun.exclude-interface'] = [];
  d['tun.include-uid'] = [];
  d['tun.exclude-uid'] = [];
  d['tun.exclude-src-port'] = [];
  d['tun.exclude-dst-port'] = [];
  return d;
}

/** numeric list keys (uids / ports are numbers in FlClash ProfileTun). */
export function isTunNumericListKey(key: string): boolean {
  return key === 'tun.include-uid' || key === 'tun.exclude-uid' || key === 'tun.exclude-src-port' ||
    key === 'tun.exclude-dst-port';
}

// ---------------------------------------------------------------------------
// General (top-level) override keys — FlClash GeneralOverrideKey (4)
// ---------------------------------------------------------------------------

export function generalOverrideSpecs(): OverrideKeySpec[] {
  return [
    os_('general.test-url', 'text', 'Test URL', 'testUrl', ''),
    os_('general.unified-delay', 'switch', 'Unified Delay', 'unifiedDelay', ''),
    os_('general.tcp-concurrent', 'switch', 'TCP Concurrent', 'tcpConcurrent', ''),
    os_('general.ipv6', 'switch', 'IPv6', '', 'ipv6Desc')
  ];
}

export function generalOverrideDefaults(): Record<string, Object> {
  const d: Record<string, Object> = {};
  d['general.test-url'] = DEFAULT_TEST_URL;
  d['general.unified-delay'] = false;
  d['general.tcp-concurrent'] = false;
  d['general.ipv6'] = false;
  return d;
}

// ---------------------------------------------------------------------------
// Section lookup
// ---------------------------------------------------------------------------

export function overrideSpecs(section: string): OverrideKeySpec[] {
  if (section === SECTION_DNS) {
    return dnsOverrideSpecs();
  }
  if (section === SECTION_SNIFFER) {
    return snifferOverrideSpecs();
  }
  if (section === SECTION_NTP) {
    return ntpOverrideSpecs();
  }
  if (section === SECTION_TUN) {
    return tunOverrideSpecs();
  }
  if (section === SECTION_GENERAL) {
    return generalOverrideSpecs();
  }
  return [];
}

export function overrideDefaults(section: string): Record<string, Object> {
  if (section === SECTION_DNS) {
    return dnsDefaults();
  }
  if (section === SECTION_SNIFFER) {
    return snifferDefaults();
  }
  if (section === SECTION_NTP) {
    return ntpDefaults();
  }
  if (section === SECTION_TUN) {
    return tunOverrideDefaults();
  }
  if (section === SECTION_GENERAL) {
    return generalOverrideDefaults();
  }
  return {};
}

/** JSON pointer for a patch path (FlClash `pointerOf`). */
export function pointerOf(path: string): string {
  return path.replace(/~/g, '~0').replace(/\//g, '~1');
}

/**
 * Recipe patch path of an override key: the flat key split at '.'.
 *   'dns.fallback-filter.geoip' → '/dns/fallback-filter/geoip'
 *   'general.unified-delay'     → '/unified-delay'   (top-level profile key)
 *   'sniffer.sniff.HTTP'        → '/sniffer/sniff/HTTP'
 */
export function overrideKeyPatchPath(key: string): string {
  const dot: number = key.indexOf('.');
  if (dot < 0) {
    return '/' + pointerOf(key);
  }
  const section: string = key.substring(0, dot);
  const rest: string = key.substring(dot + 1);
  const segs: string[] = rest.split('.');
  let out: string = section === SECTION_GENERAL ? '' : '/' + pointerOf(section);
  for (let i = 0; i < segs.length; i++) {
    out += '/' + pointerOf(segs[i]);
  }
  return out;
}

// ---------------------------------------------------------------------------
// config.patch / cors helper builders (concord schema: ConfigPatchParams)
// ---------------------------------------------------------------------------

/**
 * `tun` patch object (TunPatch: required `enable`; optional `device`,
 * `autoRoute`). `autoRoute < 0` omits the field.
 */
export function tunPatchOf(enable: boolean, device: string, autoRoute: number): Record<string, Object> {
  const t: Record<string, Object> = { 'enable': enable };
  if (device !== '') {
    t['device'] = device;
  }
  if (autoRoute >= 0) {
    t['autoRoute'] = autoRoute !== 0;
  }
  return t;
}

/** ControllerCorsPatch: absent fields keep mihomo's defaults. */
export function corsPatchOf(allowOrigins: string[], allowPrivateNetwork: number): Record<string, Object> {
  const c: Record<string, Object> = {};
  if (allowOrigins.length > 0) {
    c['allowOrigins'] = allowOrigins;
  }
  if (allowPrivateNetwork >= 0) {
    c['allowPrivateNetwork'] = allowPrivateNetwork !== 0;
  }
  return c;
}

/** Splits a comma/newline separated text into trimmed non-empty items. */
export function splitList(text: string): string[] {
  const out: string[] = [];
  const parts: string[] = text.split(/[\n,]/);
  for (let i = 0; i < parts.length; i++) {
    const v: string = parts[i].trim();
    if (v !== '') {
      out.push(v);
    }
  }
  return out;
}
