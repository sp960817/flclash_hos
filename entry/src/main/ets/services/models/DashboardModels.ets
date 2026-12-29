/**
 * Dashboard / probe / IP-quality DTOs + pure parsers (WS6).
 *
 * Mirrors FlClash v0.9.7:
 *   - views/dashboard/widget_registry.dart + models/config.dart  (widget registry, default slots)
 *   - core/service_probe.dart                                     (ServiceTarget, ServiceCheck, ipInfoSources)
 *   - models/ip_quality.dart + common/ip_quality.dart             (IpQuality score/type/deductions, source parsers)
 *
 * Concord pin schema (`schema/api.json`): probe.outboundIp → OutboundIp,
 * probe.services → ServiceList {items: ServiceItem[]}, mitm.certificate → {certificate},
 * mitm.moduleStatus → {modules: MitmModuleStatus[]}.
 *
 * Pure: no HarmonyOS imports so tools/protocol_check-style checks can load it.
 */
import {
  asObjectArray,
  asRecord,
  recBool,
  recNum,
  recOptNum,
  recOptStr,
  recStr,
  recStrArray
} from './CoreModels';

// ---------------------------------------------------------------------------
// Widget registry (FlClash DashboardWidget enum + dashboard edit defaults)
// ---------------------------------------------------------------------------

export const WIDGET_CURRENT_OUTBOUND: string = 'currentOutbound';
export const WIDGET_NETWORK_SPEED: string = 'networkSpeed';
export const WIDGET_OUTBOUND_MODE: string = 'outboundMode';
export const WIDGET_PROFILES: string = 'profiles';
export const WIDGET_PROXY_GROUPS: string = 'proxyGroups';
export const WIDGET_CONNECTION_STATS: string = 'connectionStats';
export const WIDGET_INTRANET_IP: string = 'intranetIp';
export const WIDGET_MEMORY_INFO: string = 'memoryInfo';
export const WIDGET_USAGE_TODAY: string = 'usageToday';
export const WIDGET_SERVICE_STATUS: string = 'serviceStatus';
export const WIDGET_CONFIG_WARNINGS: string = 'configWarnings';
export const WIDGET_TAILNET_STATUS: string = 'tailnetStatus';
export const WIDGET_MITM_STATUS: string = 'mitmStatus';

export class DashboardWidgetDef {
  id: string = '';
  /** l10n key (services/Strings.ets K.*) */
  titleKey: string = '';
  /** optional description l10n key ('' = none) */
  descKey: string = '';
  removable: boolean = true;

  constructor(id: string, titleKey: string, descKey: string, removable: boolean) {
    this.id = id;
    this.titleKey = titleKey;
    this.descKey = descKey;
    this.removable = removable;
  }
}

/** Every card FlClash v0.9.7 registers for the dashboard (the starter card is never removable). */
export const DASHBOARD_WIDGETS: DashboardWidgetDef[] = [
  new DashboardWidgetDef(WIDGET_CURRENT_OUTBOUND, 'status', 'currentOutboundDesc', false),
  new DashboardWidgetDef(WIDGET_NETWORK_SPEED, 'networkSpeed', '', true),
  new DashboardWidgetDef(WIDGET_OUTBOUND_MODE, 'outboundMode', '', true),
  new DashboardWidgetDef(WIDGET_PROFILES, 'profile', '', true),
  new DashboardWidgetDef(WIDGET_PROXY_GROUPS, 'proxyGroup', '', true),
  new DashboardWidgetDef(WIDGET_CONNECTION_STATS, 'connectionStats', 'connectionStatsDesc', true),
  new DashboardWidgetDef(WIDGET_INTRANET_IP, 'intranetIP', '', true),
  new DashboardWidgetDef(WIDGET_MEMORY_INFO, 'memoryInfo', 'memoryInfoDesc', true),
  new DashboardWidgetDef(WIDGET_USAGE_TODAY, 'trafficUsage', '', true),
  new DashboardWidgetDef(WIDGET_SERVICE_STATUS, 'serviceStatus', '', true),
  new DashboardWidgetDef(WIDGET_CONFIG_WARNINGS, 'configWarnings', '', true),
  new DashboardWidgetDef(WIDGET_TAILNET_STATUS, 'tailscale', '', true),
  new DashboardWidgetDef(WIDGET_MITM_STATUS, 'mitm', '', true)
];

/** FlClash androidDefaultDashboardWidgets — what a phone starts with. */
export const DEFAULT_DASHBOARD_SLOTS: string[] = [
  WIDGET_CURRENT_OUTBOUND,
  WIDGET_NETWORK_SPEED,
  WIDGET_OUTBOUND_MODE,
  WIDGET_PROFILES,
  WIDGET_PROXY_GROUPS
];

export function isKnownWidget(id: string): boolean {
  for (const def of DASHBOARD_WIDGETS) {
    if (def.id === id) {
      return true;
    }
  }
  return false;
}

export function widgetDefOf(id: string): DashboardWidgetDef | null {
  for (const def of DASHBOARD_WIDGETS) {
    if (def.id === id) {
      return def;
    }
  }
  return null;
}

/**
 * Same contract as FlClash `dashboardWidgetsFromJson`: drop unknown ids, dedupe,
 * keep order, and put the starter card back when a saved layout lacks it.
 */
export function normalizeSlots(input: string[]): string[] {
  const out: string[] = [];
  for (const id of input) {
    if (isKnownWidget(id) && out.indexOf(id) < 0) {
      out.push(id);
    }
  }
  if (out.indexOf(WIDGET_CURRENT_OUTBOUND) < 0) {
    out.unshift(WIDGET_CURRENT_OUTBOUND);
  }
  return out;
}

/**
 * Running duration of a VPN session in milliseconds, or -1 when unknown/stale.
 *
 * Prefers the monotonic boot clock (`startedUptimeMs`), which includes deep
 * sleep and ignores wall-clock jumps. If the stored uptime is ahead of the
 * current boot clock the device rebooted: the old session cannot be live, so
 * -1 (never fall back to wall time for that case). Wall time is a bounded,
 * non-negative fallback only for sessions without a monotonic stamp.
 */
export function computeSessionElapsedMs(startedAt: number, startedUptimeMs: number,
  wallNow: number, uptimeNow: number): number {
  const hasStartUptime = isFinite(startedUptimeMs) && startedUptimeMs > 0;
  const hasUptime = isFinite(uptimeNow) && uptimeNow > 0;
  if (hasStartUptime && hasUptime) {
    if (uptimeNow < startedUptimeMs) {
      return -1;
    }
    return Math.floor(uptimeNow - startedUptimeMs);
  }
  if (isFinite(startedAt) && startedAt > 0 && isFinite(wallNow) && wallNow >= startedAt) {
    return Math.floor(wallNow - startedAt);
  }
  return -1;
}

/** Formats elapsed milliseconds as HH:MM:SS (hours do not wrap at 24). */
export function formatRunTime(ms: number): string {
  const total: number = isFinite(ms) && ms > 0 ? Math.floor(ms / 1000) : 0;
  const hours: number = Math.floor(total / 3600);
  const minutes: number = Math.floor((total % 3600) / 60);
  const seconds: number = total % 60;
  const pad = (value: number): string => value < 10 ? '0' + value.toString() : value.toString();
  return pad(hours) + ':' + pad(minutes) + ':' + pad(seconds);
}

// ---------------------------------------------------------------------------
// probe.outboundIp → OutboundIp (schema $defs/OutboundIp)
// ---------------------------------------------------------------------------

export interface OutboundIpResult {
  url: string;
  body: string;
  delay: number;
  chains: string[];
  error: string;
  hasError: boolean;
  epoch: number;
  version: number;
  route: string;
  reused: boolean;
}

export function parseOutboundIpResult(value: Object | null): OutboundIpResult | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const err = recOptStr(rec, 'error');
  return {
    url: recStr(rec, 'url', ''),
    body: recStr(rec, 'body', ''),
    delay: recNum(rec, 'delay', 0),
    chains: recStrArray(rec, 'chains'),
    error: err !== undefined ? err : '',
    hasError: err !== undefined,
    epoch: recNum(rec, 'epoch', 0),
    version: recNum(rec, 'version', 0),
    route: recOptStr(rec, 'route') ?? '',
    reused: recBool(rec, 'reused', false)
  };
}

// ---------------------------------------------------------------------------
// IpInfo — FlClash core/service_probe.dart `ipInfoSources` + IpInfo.from*
// ---------------------------------------------------------------------------

export interface IpInfo {
  ip: string;
  countryCode: string;
}

export const IP_INFO_URLS: string[] = [
  'https://www.cloudflare.com/cdn-cgi/trace',
  'https://api.ip.sb/geoip',
  'https://ipinfo.io/json',
  'https://ipwho.is',
  'https://get.geojs.io/v1/ip/geo.json',
  'https://api.country.is',
  'https://api.ipquery.io/?format=json',
  'https://ident.me/json'
];

export function validIpInfo(ip: string, countryCode: string): IpInfo | null {
  if (ip === '' || countryCode === '') {
    return null;
  }
  return { ip: ip, countryCode: countryCode };
}

function jsonRecordOf(body: string): Record<string, Object> | null {
  try {
    return asRecord(JSON.parse(body) as Object);
  } catch (err) {
    return null;
  }
}

function ipInfoFromJson(body: string, ipKey: string, countryKey: string): IpInfo | null {
  const rec = jsonRecordOf(body);
  if (rec === null) {
    return null;
  }
  const ip = recOptStr(rec, ipKey);
  const cc = recOptStr(rec, countryKey);
  if (ip === undefined || cc === undefined) {
    return null;
  }
  return validIpInfo(ip, cc);
}

function parseCloudflareTrace(body: string): IpInfo | null {
  const fields: Record<string, string> = {};
  const lines: string[] = body.split('\n');
  for (const line of lines) {
    const sep: number = line.indexOf('=');
    if (sep > 0) {
      fields[line.substring(0, sep)] = line.substring(sep + 1).trim();
    }
  }
  const ip: string | undefined = fields['ip'];
  const loc: string | undefined = fields['loc'];
  if (ip === undefined || loc === undefined) {
    return null;
  }
  return validIpInfo(ip, loc);
}

/** Parses one `probe.outboundIp` body by the URL it came from; null when it is not an answer we know. */
export function parseIpInfo(url: string, body: string): IpInfo | null {
  if (body === '') {
    return null;
  }
  if (url === 'https://www.cloudflare.com/cdn-cgi/trace') {
    return parseCloudflareTrace(body);
  }
  if (url === 'https://api.ip.sb/geoip') {
    return ipInfoFromJson(body, 'ip', 'country_code');
  }
  if (url === 'https://ipinfo.io/json') {
    return ipInfoFromJson(body, 'ip', 'country');
  }
  if (url === 'https://ipwho.is') {
    return ipInfoFromJson(body, 'ip', 'country_code');
  }
  if (url === 'https://get.geojs.io/v1/ip/geo.json') {
    return ipInfoFromJson(body, 'ip', 'country_code');
  }
  if (url === 'https://api.country.is') {
    return ipInfoFromJson(body, 'ip', 'country');
  }
  if (url === 'https://api.ipquery.io/?format=json') {
    const rec = jsonRecordOf(body);
    if (rec === null) {
      return null;
    }
    const ip = recOptStr(rec, 'ip');
    const location = asRecord(rec['location']);
    if (ip === undefined || location === null) {
      return null;
    }
    const cc = recOptStr(location, 'country_code');
    if (cc === undefined) {
      return null;
    }
    return validIpInfo(ip, cc);
  }
  if (url === 'https://ident.me/json') {
    return ipInfoFromJson(body, 'ip', 'cc');
  }
  return null;
}

/** Country code → flag emoji (regional indicator symbols), '' for unknown. */
export function flagEmoji(countryCode: string): string {
  const cc: string = countryCode.trim().toUpperCase();
  if (cc.length !== 2) {
    return '';
  }
  const a: number = cc.charCodeAt(0);
  const b: number = cc.charCodeAt(1);
  if (a < 65 || a > 90 || b < 65 || b > 90) {
    return '';
  }
  return String.fromCodePoint(0x1F1E6 + (a - 65)) + String.fromCodePoint(0x1F1E6 + (b - 65));
}

// ---------------------------------------------------------------------------
// probe.services → ServiceList / ServiceItem (FlClash ServiceTarget + ServiceProbeStatus)
// ---------------------------------------------------------------------------

export class ServiceTarget {
  id: string = '';
  label: string = '';
  icon: string = '';

  constructor(id: string, label: string, icon: string) {
    this.id = id;
    this.label = label;
    this.icon = icon;
  }
}

/** FlClash ServiceTarget.values, in order. */
export const SERVICE_TARGETS: ServiceTarget[] = [
  new ServiceTarget('google', 'Google', 'google'),
  new ServiceTarget('github', 'GitHub', 'github'),
  new ServiceTarget('youtube', 'YouTube', 'youtube'),
  new ServiceTarget('chatgpt', 'ChatGPT', 'openai'),
  new ServiceTarget('claude', 'Claude', 'claude'),
  new ServiceTarget('gemini', 'Gemini', 'gemini'),
  new ServiceTarget('netflix', 'Netflix', 'netflix'),
  new ServiceTarget('disney-plus', 'Disney+', 'disneyplus'),
  new ServiceTarget('prime-video', 'Prime Video', 'primevideo'),
  new ServiceTarget('spotify', 'Spotify', 'spotify'),
  new ServiceTarget('tiktok', 'TikTok', 'tiktok'),
  new ServiceTarget('discord', 'Discord', 'discord'),
  new ServiceTarget('bilibili', 'Bilibili', 'bilibili')
];

export function serviceTargetLabel(name: string): string {
  for (const t of SERVICE_TARGETS) {
    if (t.id === name) {
      return t.label;
    }
  }
  return name;
}

export interface ServiceCheck {
  name: string;
  status: string;
  region: string;
  ip: string;
  delay: number;
  chains: string[];
  checkedAt: number;
  epoch: number;
  version: number;
}

export function parseServiceList(value: Object | null): ServiceCheck[] {
  const rec = asRecord(value);
  if (rec === null) {
    return [];
  }
  const items = asObjectArray(rec['items']);
  const out: ServiceCheck[] = [];
  for (const item of items) {
    const r = asRecord(item);
    if (r === null) {
      continue;
    }
    out.push({
      name: recStr(r, 'name', ''),
      status: recStr(r, 'status', 'failed'),
      region: recStr(r, 'region', ''),
      ip: recStr(r, 'ip', ''),
      delay: recNum(r, 'delay', 0),
      chains: recStrArray(r, 'chains'),
      checkedAt: recNum(r, 'checkedAt', 0),
      epoch: recNum(r, 'epoch', 0),
      version: recNum(r, 'version', 0)
    });
  }
  return out;
}

/** ServiceProbeStatus id → l10n key (Strings.t). */
export function serviceStatusLabelKey(status: string): string {
  if (status === 'available') {
    return 'serviceAvailable';
  }
  if (status === 'unavailable') {
    return 'serviceUnavailable';
  }
  if (status === 'restricted') {
    return 'serviceRestricted';
  }
  if (status === 'disallowed-isp') {
    return 'serviceDisallowedIsp';
  }
  if (status === 'blocked') {
    return 'serviceBlocked';
  }
  if (status === 'unsupported-region') {
    return 'serviceUnsupportedRegion';
  }
  if (status === 'originals-only') {
    return 'serviceOriginalsOnly';
  }
  if (status === 'coming-soon') {
    return 'serviceComingSoon';
  }
  if (status === 'timeout') {
    return 'timeout';
  }
  return 'serviceFailed';
}

export function serviceStatusIsOk(status: string): boolean {
  return status === 'available';
}

/** pending() in FlClash ServiceProbeStatus: not an answer yet. */
export function serviceStatusIsPending(status: string): boolean {
  return status === 'pending' || status === '';
}

// ---------------------------------------------------------------------------
// mitm.certificate / mitm.moduleStatus
// ---------------------------------------------------------------------------

export interface MitmCertificateInfo {
  pem: string;
  fingerprint: string;
  subject: string;
  notBefore: string;
  notAfter: string;
}

/** mitm.certificate → {certificate: {pem, fingerprint, subject, not-before, not-after} | null}. */
export function parseMitmCertificate(value: Object | null): MitmCertificateInfo | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const cert = asRecord(rec['certificate']);
  if (cert === null) {
    return null;
  }
  return {
    pem: recStr(cert, 'pem', ''),
    fingerprint: recStr(cert, 'fingerprint', ''),
    subject: recStr(cert, 'subject', ''),
    notBefore: recStr(cert, 'not-before', ''),
    notAfter: recStr(cert, 'not-after', '')
  };
}

export interface MitmModuleSummary {
  name: string;
  enabled: boolean;
  inForce: boolean;
  problem: string;
  offReason: string;
}

/** mitm.moduleStatus → {modules: MitmModuleStatus[]} reduced to the consent summary. */
export function parseMitmModules(value: Object | null): MitmModuleSummary[] {
  const rec = asRecord(value);
  if (rec === null) {
    return [];
  }
  const items = asObjectArray(rec['modules']);
  const out: MitmModuleSummary[] = [];
  for (const item of items) {
    const r = asRecord(item);
    if (r === null) {
      continue;
    }
    const problem = recOptStr(r, 'problem') ?? '';
    let offReason = '';
    const off = asRecord(r['off']);
    if (off !== null) {
      offReason = recOptStr(off, 'reason') ?? '';
    }
    out.push({
      name: recStr(r, 'name', ''),
      enabled: recBool(r, 'enabled', false),
      inForce: recBool(r, 'inForce', false),
      problem: problem,
      offReason: offReason
    });
  }
  return out;
}

// ---------------------------------------------------------------------------
// IP quality — FlClash models/ip_quality.dart + common/ip_quality.dart
// ---------------------------------------------------------------------------

export type IpType = 'residential' | 'mobile' | 'business' | 'hosting';
export type IpQualityLevel = 'good' | 'normal' | 'risky';
export type IpFlag = 'vpn' | 'proxy' | 'tor' | 'abuser';
export type IpQualitySourceId = 'identMe' | 'ipApiCom' | 'ipQuery' | 'ipLocate' | 'proxyCheck' | 'ipApiIs';

export const IP_SCORE_GOOD: number = 80;
export const IP_SCORE_NORMAL: number = 50;

/** enum IpQualitySource(site label). Scoring order first, then fallbacks. */
export class IpQualitySourceDef {
  id: IpQualitySourceId = 'identMe';
  label: string = '';

  constructor(id: IpQualitySourceId, label: string) {
    this.id = id;
    this.label = label;
  }
}

export const IP_QUALITY_SCORING: IpQualitySourceDef[] = [
  new IpQualitySourceDef('ipLocate', 'iplocate.io'),
  new IpQualitySourceDef('ipQuery', 'ipquery.io'),
  new IpQualitySourceDef('proxyCheck', 'proxycheck.io')
];

export const IP_QUALITY_FALLBACKS: IpQualitySourceDef[] = [
  new IpQualitySourceDef('identMe', 'ident.me'),
  new IpQualitySourceDef('ipApiCom', 'ip-api.com'),
  new IpQualitySourceDef('ipApiIs', 'ipapi.is')
];

/** Source request URL for a given address (common/ip_quality.dart `_urlOf`). */
export function ipQualityUrl(source: IpQualitySourceId, ip: string): string {
  if (source === 'identMe') {
    return 'https://ident.me/json';
  }
  if (source === 'ipApiCom') {
    return 'http://ip-api.com/json/' + ip + '?fields=status,isp,org,as,mobile,proxy,hosting';
  }
  if (source === 'ipQuery') {
    return 'https://api.ipquery.io/' + ip + '?format=json';
  }
  if (source === 'ipLocate') {
    return 'https://iplocate.io/api/lookup/' + ip;
  }
  if (source === 'proxyCheck') {
    return 'https://proxycheck.io/v3/' + ip;
  }
  return 'https://api.ipapi.is/?q=' + ip;
}

export function ipQualitySourceLabel(source: string): string {
  const all: IpQualitySourceDef[] = IP_QUALITY_SCORING.concat(IP_QUALITY_FALLBACKS);
  for (const def of all) {
    if (def.id === source) {
      return def.label;
    }
  }
  return source;
}

export class IpSourceReport {
  source: string = '';
  vpn: boolean | null = null;
  proxy: boolean | null = null;
  tor: boolean | null = null;
  abuser: boolean | null = null;

  constructor(source: string) {
    this.source = source;
  }
}

export class IpQuality {
  ip: string = '';
  type: IpType = 'residential';
  reports: IpSourceReport[] = [];
  organization: string = '';
  asn: number = 0;
}

export class IpFlagTally {
  hits: number = 0;
  reporters: number = 0;
}

export class IpDeduction {
  /** '' for the type deduction, else an IpFlag. */
  flag: string = '';
  points: number = 0;
}

export interface IpQualityFailure {
  source: string;
  /** IpQualitySourceStatus id: noType | timeout | rateLimited | failed | ipMismatch */
  status: string;
}

export interface IpQualityLookup {
  quality: IpQuality | null;
  failures: IpQualityFailure[];
}

/** One source's parsed answer; failure '' means ok. */
export interface IpQualityAnswer {
  source: string;
  report: IpSourceReport | null;
  type: string;
  assumesResidential: boolean;
  organization: string;
  asn: number;
  failure: string;
}

function failedAnswer(source: string, failure: string): IpQualityAnswer {
  return {
    source: source,
    report: null,
    type: '',
    assumesResidential: false,
    organization: '',
    asn: 0,
    failure: failure
  };
}

function flagOf(value: Object | undefined | null): boolean {
  return value === true;
}

function reported(value: Object | undefined | null): boolean | null {
  if (value === true) {
    return true;
  }
  if (value === false) {
    return false;
  }
  return null;
}

function textOf(value: Object | undefined | null): string {
  if (typeof value === 'string') {
    const s: string = value as string;
    if (s !== '') {
      return s;
    }
  }
  return '';
}

function asnOf(value: Object | undefined | null): number {
  let n: number = 0;
  if (typeof value === 'number') {
    n = Math.floor(value as number);
  } else if (typeof value === 'string') {
    const m: RegExpMatchArray | null = (value as string).match(/\d+/);
    if (m !== null) {
      n = parseInt(m[0], 10);
    }
  }
  if (isNaN(n) || n === 0) {
    return 0;
  }
  return n;
}

function declaredType(value: Object | undefined | null): string {
  if (value === 'isp') {
    return 'residential';
  }
  if (value === 'business' || value === 'education' || value === 'government' || value === 'banking') {
    return 'business';
  }
  if (value === 'hosting') {
    return 'hosting';
  }
  return '';
}

function pickType(hosting: boolean, mobile: boolean, declared: string): string {
  if (hosting || declared === 'hosting') {
    return 'hosting';
  }
  if (mobile) {
    return 'mobile';
  }
  return declared;
}

function reportIsEmpty(report: IpSourceReport): boolean {
  return report.vpn === null && report.proxy === null && report.tor === null && report.abuser === null;
}

function buildAnswer(source: string, report: IpSourceReport, type: string, assumesResidential: boolean,
  organization: string, asn: number): IpQualityAnswer {
  // `_answer`: a silent answer (no type, no assumption, no flag reported) says nothing.
  if (type === '' && !assumesResidential && reportIsEmpty(report)) {
    return failedAnswer(source, 'noType');
  }
  return {
    source: source,
    report: report,
    type: type,
    assumesResidential: assumesResidential,
    organization: organization,
    asn: asn,
    failure: ''
  };
}

function fromIdentMe(ip: string, json: Record<string, Object>): IpQualityAnswer {
  if (recOptStr(json, 'ip') !== ip) {
    return failedAnswer('identMe', 'ipMismatch');
  }
  return buildAnswer('identMe', new IpSourceReport('identMe'), declaredType(json['type']), false,
    textOf(json['aso']), asnOf(json['asn']));
}

function fromIpApiCom(ip: string, json: Record<string, Object>): IpQualityAnswer {
  if (recOptStr(json, 'status') !== 'success') {
    return failedAnswer('ipApiCom', 'failed');
  }
  const report = new IpSourceReport('ipApiCom');
  report.proxy = reported(json['proxy']);
  let org = textOf(json['org']);
  if (org === '') {
    org = textOf(json['isp']);
  }
  const type = pickType(flagOf(json['hosting']), flagOf(json['mobile']), '');
  return buildAnswer('ipApiCom', report, type, true, org, asnOf(json['as']));
}

function fromIpQuery(ip: string, json: Record<string, Object>): IpQualityAnswer {
  const risk = asRecord(json['risk']);
  if (risk === null) {
    return failedAnswer('ipQuery', 'failed');
  }
  const isp = asRecord(json['isp']);
  const report = new IpSourceReport('ipQuery');
  report.vpn = reported(risk['is_vpn']);
  report.proxy = reported(risk['is_proxy']);
  report.tor = reported(risk['is_tor']);
  let org = '';
  let asn = 0;
  if (isp !== null) {
    org = textOf(isp['org']);
    if (org === '') {
      org = textOf(isp['isp']);
    }
    asn = asnOf(isp['asn']);
  }
  const type = pickType(flagOf(risk['is_datacenter']), flagOf(risk['is_mobile']), '');
  return buildAnswer('ipQuery', report, type, true, org, asn);
}

function fromIpLocate(ip: string, json: Record<string, Object>): IpQualityAnswer {
  const privacy = asRecord(json['privacy']);
  const company = asRecord(json['company']);
  const asnRec = asRecord(json['asn']);
  const report = new IpSourceReport('ipLocate');
  if (privacy !== null) {
    report.vpn = reported(privacy['is_vpn']);
    report.proxy = reported(privacy['is_proxy']);
    report.tor = reported(privacy['is_tor']);
    report.abuser = reported(privacy['is_abuser']);
  }
  let declared = '';
  let org = '';
  let asn = 0;
  if (company !== null) {
    declared = declaredType(company['type']);
    org = textOf(company['name']);
  }
  if (asnRec !== null) {
    if (declared === '') {
      declared = declaredType(asnRec['type']);
    }
    if (org === '') {
      org = textOf(asnRec['name']);
    }
    asn = asnOf(asnRec['asn']);
  }
  const hosting = privacy !== null && flagOf(privacy['is_hosting']);
  return buildAnswer('ipLocate', report, pickType(hosting, false, declared), false, org, asn);
}

function fromProxyCheck(ip: string, json: Record<string, Object>): IpQualityAnswer {
  const status = recOptStr(json, 'status');
  if (status === 'denied') {
    return failedAnswer('proxyCheck', 'rateLimited');
  }
  if (status !== 'ok' && status !== 'warning') {
    return failedAnswer('proxyCheck', 'failed');
  }
  const result = asRecord(json[ip]);
  if (result === null) {
    return failedAnswer('proxyCheck', 'failed');
  }
  const network = asRecord(result['network']);
  const detections = asRecord(result['detections']);
  const report = new IpSourceReport('proxyCheck');
  let networkType = '';
  let org = '';
  let asn = 0;
  if (detections !== null) {
    const compromised = reported(detections['compromised']);
    const scraper = reported(detections['scraper']);
    report.vpn = reported(detections['vpn']);
    report.proxy = reported(detections['proxy']);
    report.tor = reported(detections['tor']);
    if (compromised !== null || scraper !== null) {
      report.abuser = compromised === true || scraper === true;
    }
  }
  let hosting = false;
  if (network !== null) {
    networkType = textOf(network['type']);
    org = textOf(network['organisation']);
    asn = asnOf(network['asn']);
  }
  hosting = (detections !== null && flagOf(detections['hosting'])) || networkType === 'Hosting';
  let declared = '';
  if (networkType === 'Residential') {
    declared = 'residential';
  } else if (networkType === 'Business') {
    declared = 'business';
  }
  return buildAnswer('proxyCheck', report, pickType(hosting, networkType === 'Wireless', declared), false, org, asn);
}

function fromIpApiIs(ip: string, json: Record<string, Object>): IpQualityAnswer {
  const company = asRecord(json['company']);
  const asnRec = asRecord(json['asn']);
  const report = new IpSourceReport('ipApiIs');
  report.vpn = reported(json['is_vpn']);
  report.proxy = reported(json['is_proxy']);
  report.tor = reported(json['is_tor']);
  report.abuser = reported(json['is_abuser']);
  let declared = '';
  let org = '';
  let asn = 0;
  if (company !== null) {
    declared = declaredType(company['type']);
    org = textOf(company['name']);
  }
  if (asnRec !== null) {
    if (declared === '') {
      declared = declaredType(asnRec['type']);
    }
    if (org === '') {
      org = textOf(asnRec['org']);
    }
    asn = asnOf(asnRec['asn']);
  }
  const type = pickType(flagOf(json['is_datacenter']), flagOf(json['is_mobile']), declared);
  return buildAnswer('ipApiIs', report, type, false, org, asn);
}

/**
 * Parses one quality source body. `httpStatus` is the HTTP reply code
 * (429 → rateLimited, non-200 → failed; pass 200 for bodies fetched by a proxy probe).
 */
export function parseIpQualityAnswer(source: IpQualitySourceId, ip: string, httpStatus: number,
  body: string): IpQualityAnswer {
  if (httpStatus === 429) {
    return failedAnswer(source, 'rateLimited');
  }
  if (httpStatus !== 200) {
    return failedAnswer(source, 'failed');
  }
  const json = jsonRecordOf(body);
  if (json === null) {
    return failedAnswer(source, 'failed');
  }
  try {
    if (source === 'identMe') {
      return fromIdentMe(ip, json);
    }
    if (source === 'ipApiCom') {
      return fromIpApiCom(ip, json);
    }
    if (source === 'ipQuery') {
      return fromIpQuery(ip, json);
    }
    if (source === 'ipLocate') {
      return fromIpLocate(ip, json);
    }
    if (source === 'proxyCheck') {
      return fromProxyCheck(ip, json);
    }
    return fromIpApiIs(ip, json);
  } catch (err) {
    return failedAnswer(source, 'failed');
  }
}

/** common/ip_quality.dart `_merge`: null while no source states a type. */
export function mergeIpQuality(ip: string, answers: IpQualityAnswer[]): IpQuality | null {
  const stated: string[] = [];
  const reports: IpSourceReport[] = [];
  let assumesResidential = false;
  let organization = '';
  let asn = 0;
  for (const a of answers) {
    if (a.failure !== '' || a.report === null) {
      continue;
    }
    reports.push(a.report);
    if (a.type !== '') {
      stated.push(a.type);
    }
    if (a.assumesResidential) {
      assumesResidential = true;
    }
    if (organization === '' && a.organization !== '') {
      organization = a.organization;
    }
    if (asn === 0 && a.asn !== 0) {
      asn = a.asn;
    }
  }
  let type = '';
  if (stated.indexOf('hosting') >= 0) {
    type = 'hosting';
  } else if (stated.indexOf('mobile') >= 0) {
    type = 'mobile';
  } else if (stated.length > 0) {
    type = stated[0];
  } else if (assumesResidential) {
    type = 'residential';
  }
  if (type === '') {
    return null;
  }
  const q = new IpQuality();
  q.ip = ip;
  if (type === 'hosting' || type === 'mobile' || type === 'business') {
    q.type = type;
  } else {
    q.type = 'residential';
  }
  q.reports = reports;
  q.organization = organization;
  q.asn = asn;
  return q;
}

function tallyOf(q: IpQuality, flag: string): IpFlagTally {
  let hits = 0;
  let reporters = 0;
  for (const r of q.reports) {
    let v: boolean | null = null;
    if (flag === 'vpn') {
      v = r.vpn;
    } else if (flag === 'proxy') {
      v = r.proxy;
    } else if (flag === 'tor') {
      v = r.tor;
    } else {
      v = r.abuser;
    }
    if (v !== null) {
      reporters++;
      if (v) {
        hits++;
      }
    }
  }
  const t = new IpFlagTally();
  t.hits = hits;
  t.reporters = reporters;
  return t;
}

export function ipTallyOf(q: IpQuality, flag: string): IpFlagTally {
  return tallyOf(q, flag);
}

export const IP_FLAGS: IpFlag[] = ['vpn', 'proxy', 'tor', 'abuser'];

/** models/ip_quality.dart `deductions`. */
export function ipQualityDeductions(q: IpQuality): IpDeduction[] {
  const out: IpDeduction[] = [];
  let typePoints = 0;
  if (q.type === 'business') {
    typePoints = 10;
  } else if (q.type === 'hosting') {
    typePoints = 25;
  }
  if (typePoints > 0) {
    const d = new IpDeduction();
    d.flag = '';
    d.points = typePoints;
    out.push(d);
  }
  for (const flag of IP_FLAGS) {
    const t = tallyOf(q, flag);
    if (t.hits <= 0) {
      continue;
    }
    const d = new IpDeduction();
    d.flag = flag;
    if (flag === 'vpn') {
      d.points = Math.round(15 * t.hits / t.reporters);
    } else if (flag === 'proxy') {
      d.points = Math.round(20 * t.hits / t.reporters);
    } else if (flag === 'tor') {
      d.points = 70;
    } else {
      d.points = 55;
    }
    out.push(d);
  }
  return out;
}

/** -1 when no source reports VPN, proxy and Tor (unknown, not clean). */
export function ipQualityScore(q: IpQuality | null): number {
  if (q === null) {
    return -1;
  }
  let checked = false;
  for (const r of q.reports) {
    if (r.vpn !== null && r.proxy !== null && r.tor !== null) {
      checked = true;
    }
  }
  if (!checked) {
    return -1;
  }
  let score = 100;
  for (const d of ipQualityDeductions(q)) {
    score -= d.points;
  }
  return score < 0 ? 0 : score;
}

/** '' when unknown. */
export function ipQualityLevel(score: number): string {
  if (score < 0) {
    return '';
  }
  if (score >= IP_SCORE_GOOD) {
    return 'good';
  }
  if (score >= IP_SCORE_NORMAL) {
    return 'normal';
  }
  return 'risky';
}

export function ipTypeLabelKey(type: string): string {
  if (type === 'mobile') {
    return 'ipTypeMobile';
  }
  if (type === 'business') {
    return 'ipTypeBusiness';
  }
  if (type === 'hosting') {
    return 'ipTypeHosting';
  }
  return 'ipTypeResidential';
}

export function ipTypeShortLabelKey(type: string): string {
  if (type === 'mobile') {
    return 'ipTypeMobileShort';
  }
  if (type === 'business') {
    return 'ipTypeBusinessShort';
  }
  if (type === 'hosting') {
    return 'ipTypeHostingShort';
  }
  return 'ipTypeResidentialShort';
}

export function ipFlagLabelKey(flag: string): string {
  if (flag === 'proxy') {
    return 'ipFlagProxy';
  }
  if (flag === 'tor') {
    return 'ipFlagTor';
  }
  if (flag === 'abuser') {
    return 'ipFlagAbuser';
  }
  return 'ipFlagVpn';
}

export function ipLevelLabelKey(level: string): string {
  if (level === 'good') {
    return 'ipQualityGood';
  }
  if (level === 'normal') {
    return 'ipQualityNormal';
  }
  return 'ipQualityRisky';
}

export function ipSourceStatusLabelKey(status: string): string {
  if (status === 'noType') {
    return 'ipSourceNoType';
  }
  if (status === 'timeout') {
    return 'timeout';
  }
  if (status === 'rateLimited') {
    return 'ipSourceRateLimited';
  }
  if (status === 'ipMismatch') {
    return 'ipSourceIpMismatch';
  }
  return 'serviceFailed';
}

// ---------------------------------------------------------------------------
// Small formatting helpers (DashboardText / dashboardTraffic in style.dart)
// ---------------------------------------------------------------------------

/** 1536 → '1.5 KB' style traffic text (FlClash `bytes.traffic`). */
export function trafficText(bytes: number): string {
  if (!isFinite(bytes) || bytes <= 0) {
    return '0 B';
  }
  const units: string[] = ['B', 'KB', 'MB', 'GB', 'TB'];
  let value: number = bytes;
  let idx = 0;
  while (value >= 1024 && idx < units.length - 1) {
    value = value / 1024;
    idx++;
  }
  const digits: number = value >= 100 || idx === 0 ? 0 : (value >= 10 ? 1 : 2);
  return value.toFixed(digits) + ' ' + units[idx];
}

export function speedText(bytesPerSec: number): string {
  return trafficText(bytesPerSec) + '/s';
}

/** 1234 → '1,234'; ≥ 100000 keeps plain digits like FlClash dashboardCount. */
export function groupCount(count: number): string {
  const n: number = Math.floor(count);
  if (n < 0) {
    return '0';
  }
  const s: string = n.toString();
  if (n >= 100000) {
    return s;
  }
  let out = '';
  for (let i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 === 0) {
      out += ',';
    }
    out += s.charAt(i);
  }
  return out;
}
