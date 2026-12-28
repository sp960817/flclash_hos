/**
 * WS4 proxy models — pure (no HarmonyOS imports, unit-checkable like CoreModels).
 *
 * Mirrors FlClash v0.9.7:
 *  - `models/config.dart` ProxiesStyleProps {type, sortType, layout, iconStyle,
 *    cardType, hideTimeoutProxies} (enum names: ProxiesType tab|list,
 *    ProxiesSortType none|delay|name, ProxiesLayout loose|standard|tight,
 *    ProxiesIconStyle filled|plain|hidden, ProxyCardType loose|standard|compact)
 *  - `providers/actions/proxies.dart` delay test defaults (defaultDelayTestTimeout
 *    = 8000 ms in lib/common/constant.dart)
 * and the concord pin `provider.*` result shapes (crates/proto + convert.rs):
 *   provider.list → {providers: ProviderInfo[]}
 *   provider.get  → ProviderInfo
 *   ProviderInfo {name, type: "proxy"|"rule", vehicleType, count, path,
 *                 updatedAt?, subscriptionInfo?, testUrl?, expectedStatus?,
 *                 behavior?, format?}
 */
import { asRecord, asObjectArray, recStr, recOptStr, recNum, recOptNum } from './CoreModels';

// ---------------------------------------------------------------------------
// FlClash ProxiesStyleProps (prefs; persisted by ProxiesState via SettingsStore)
// ---------------------------------------------------------------------------

export interface ProxiesStyleProps {
  /** ProxiesType: 'tab' | 'list' */
  type: string;
  /** ProxiesSortType: 'none' | 'delay' | 'name' */
  sortType: string;
  /** ProxiesLayout: 'loose' | 'standard' | 'tight' */
  layout: string;
  /** ProxiesIconStyle: 'filled' | 'plain' | 'hidden' */
  iconStyle: string;
  /** ProxyCardType: 'loose' | 'standard' | 'compact' */
  cardType: string;
  hideTimeoutProxies: boolean;
}

export const PROXIES_TYPES: string[] = ['tab', 'list'];
export const PROXIES_SORT_TYPES: string[] = ['none', 'delay', 'name'];
export const PROXIES_LAYOUTS: string[] = ['loose', 'standard', 'tight'];
export const PROXIES_ICON_STYLES: string[] = ['filled', 'plain', 'hidden'];
export const PROXY_CARD_TYPES: string[] = ['loose', 'standard', 'compact'];

/** FlClash defaultProxiesStyleProps: list / none / standard / filled / standard / false. */
export function defaultProxiesStyle(): ProxiesStyleProps {
  return {
    type: 'list',
    sortType: 'none',
    layout: 'standard',
    iconStyle: 'filled',
    cardType: 'standard',
    hideTimeoutProxies: false
  };
}

function pick(value: string, allowed: string[], fallback: string): string {
  return allowed.indexOf(value) >= 0 ? value : fallback;
}

/** Clamps values loaded from prefs to the FlClash enum sets. */
export function normalizeProxiesStyle(s: ProxiesStyleProps): ProxiesStyleProps {
  const out: ProxiesStyleProps = defaultProxiesStyle();
  out.type = pick(s.type, PROXIES_TYPES, out.type);
  out.sortType = pick(s.sortType, PROXIES_SORT_TYPES, out.sortType);
  out.layout = pick(s.layout, PROXIES_LAYOUTS, out.layout);
  out.iconStyle = pick(s.iconStyle, PROXIES_ICON_STYLES, out.iconStyle);
  out.cardType = pick(s.cardType, PROXY_CARD_TYPES, out.cardType);
  out.hideTimeoutProxies = s.hideTimeoutProxies;
  return out;
}

/** Copies a style object (ArkUI @State needs a new reference to re-render). */
export function cloneProxiesStyle(s: ProxiesStyleProps): ProxiesStyleProps {
  const out: ProxiesStyleProps = defaultProxiesStyle();
  out.type = s.type;
  out.sortType = s.sortType;
  out.layout = s.layout;
  out.iconStyle = s.iconStyle;
  out.cardType = s.cardType;
  out.hideTimeoutProxies = s.hideTimeoutProxies;
  return out;
}

// ---------------------------------------------------------------------------
// Delay settings (FlClash CoreOptions: testUrl / delayTestTimeout / expected)
// ---------------------------------------------------------------------------

export interface DelaySettings {
  /** Probe URL (group.testUrl wins over this). */
  url: string;
  /** Milliseconds (concord delay.test / delay.run `timeout`). */
  timeout: number;
  /** Status ranges such as "200/204/300-399"; '' = core default (any). */
  expected: string;
}

export const DEFAULT_DELAY_URL: string = 'https://www.gstatic.com/generate_204';
/** FlClash lib/common/constant.dart `defaultDelayTestTimeout = 8000`. */
export const DEFAULT_DELAY_TIMEOUT: number = 8000;

export function defaultDelaySettings(): DelaySettings {
  return { url: DEFAULT_DELAY_URL, timeout: DEFAULT_DELAY_TIMEOUT, expected: '' };
}

/**
 * FlClash app setting `delayTestTimeout` is milliseconds (default 8000). A
 * small value (1..99) is read as seconds so a "10" typed by a user still works.
 */
export function normalizeTimeoutMs(value: number): number {
  if (value <= 0) {
    return DEFAULT_DELAY_TIMEOUT;
  }
  return value < 100 ? value * 1000 : value;
}

// ---------------------------------------------------------------------------
// Delay state helpers (FlClash lib/ui/delay_color.dart + Clash conventions)
// ---------------------------------------------------------------------------

export const DELAY_TIMEOUT: number = -1;
export const DELAY_FAILED: number = -2;

/** 'none' | 'good' (<600ms) | 'warn' (>=600ms) | 'fail' (<0). */
export function delayKind(delay: number | undefined): string {
  if (delay === undefined) {
    return 'none';
  }
  if (delay < 0) {
    return 'fail';
  }
  return delay < 600 ? 'good' : 'warn';
}

/** One proxy.states delay history record (same shape as CoreModels.DelayRecord). */
export interface DelayHistoryEntry {
  time: number;
  delay: number;
}

/** Latest non-zero delay recorded in a proxy.states history. */
export function latestHistoryDelay(history: DelayHistoryEntry[]): number | undefined {
  let out: number | undefined = undefined;
  for (const h of history) {
    if (h.delay === 0) {
      out = DELAY_TIMEOUT;
    } else {
      out = h.delay;
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// Providers (concord provider.list / provider.get / provider.update /
// provider.healthCheck / provider.sideLoad)
// ---------------------------------------------------------------------------

export interface SubscriptionInfo {
  upload: number;
  download: number;
  total: number;
  expire: number;
}

export interface ProviderInfo {
  name: string;
  /** 'proxy' | 'rule' (concord ProviderKind). */
  type: string;
  /** 'HTTP' | 'File' | 'Inline' | 'Compatible' (vehicle type). */
  vehicleType: string;
  count: number;
  path: string;
  /** Milliseconds since epoch; 0 = never loaded (schema: absent). */
  updatedAt: number;
  upload: number;
  download: number;
  total: number;
  expire: number;
  hasSubscriptionInfo: boolean;
  testUrl: string;
  expectedStatus: string;
  behavior: string;
  format: string;
  /** Raw JSON of this ProviderInfo (shown in the detail sheet). */
  raw: string;
}

export function emptyProviderInfo(): ProviderInfo {
  return {
    name: '',
    type: 'proxy',
    vehicleType: '',
    count: 0,
    path: '',
    updatedAt: 0,
    upload: 0,
    download: 0,
    total: 0,
    expire: 0,
    hasSubscriptionInfo: false,
    testUrl: '',
    expectedStatus: '',
    behavior: '',
    format: '',
    raw: ''
  };
}

export function parseProviderInfo(value: Object | null): ProviderInfo | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const out: ProviderInfo = emptyProviderInfo();
  out.name = recStr(rec, 'name', '');
  out.type = recStr(rec, 'type', 'proxy');
  out.vehicleType = recStr(rec, 'vehicleType', '');
  out.count = recNum(rec, 'count', 0);
  out.path = recStr(rec, 'path', '');
  const updatedAt: number | undefined = recOptNum(rec, 'updatedAt');
  out.updatedAt = updatedAt !== undefined ? updatedAt : 0;
  const sub = asRecord(rec['subscriptionInfo']);
  if (sub !== null) {
    out.hasSubscriptionInfo = true;
    out.upload = recNum(sub, 'upload', 0);
    out.download = recNum(sub, 'download', 0);
    out.total = recNum(sub, 'total', 0);
    out.expire = recNum(sub, 'expire', 0);
  }
  const testUrl: string | undefined = recOptStr(rec, 'testUrl');
  out.testUrl = testUrl !== undefined ? testUrl : '';
  const expectedStatus: string | undefined = recOptStr(rec, 'expectedStatus');
  out.expectedStatus = expectedStatus !== undefined ? expectedStatus : '';
  const behavior: string | undefined = recOptStr(rec, 'behavior');
  out.behavior = behavior !== undefined ? behavior : '';
  const format: string | undefined = recOptStr(rec, 'format');
  out.format = format !== undefined ? format : '';
  try {
    out.raw = JSON.stringify(value, null, 2);
  } catch (err) {
    out.raw = '';
  }
  return out;
}

/** provider.list result {providers:[ProviderInfo]}. */
export function parseProviderList(value: Object | null): ProviderInfo[] {
  const out: ProviderInfo[] = [];
  const rec = asRecord(value);
  if (rec === null) {
    return out;
  }
  for (const item of asObjectArray(rec['providers'])) {
    const info: ProviderInfo | null = parseProviderInfo(item);
    if (info !== null) {
      out.push(info);
    }
  }
  return out;
}

/** Pretty-prints a proxy.definition `proxy` value (raw engine config). */
export function definitionText(value: Object | null): string {
  if (value === null || value === undefined) {
    return '';
  }
  try {
    return JSON.stringify(value, null, 2);
  } catch (err) {
    return '';
  }
}

// ---------------------------------------------------------------------------
// Node type initials for the card icon tile (iconStyle filled/plain)
// ---------------------------------------------------------------------------

export function nodeTypeInitials(type: string): string {
  const t: string = type.toLowerCase();
  if (t === 'shadowsocks' || t === 'ss') {
    return 'SS';
  }
  if (t === 'shadowsocksr' || t === 'ssr') {
    return 'SR';
  }
  if (t === 'vmess') {
    return 'VM';
  }
  if (t === 'vless') {
    return 'VL';
  }
  if (t === 'trojan') {
    return 'TR';
  }
  if (t === 'hysteria') {
    return 'HY';
  }
  if (t === 'hysteria2' || t === 'hy2') {
    return 'H2';
  }
  if (t === 'tuic') {
    return 'TU';
  }
  if (t === 'wireguard') {
    return 'WG';
  }
  if (t === 'socks' || t === 'socks5') {
    return 'S5';
  }
  if (t === 'http') {
    return 'HT';
  }
  if (t === 'direct') {
    return 'D';
  }
  if (t === 'reject' || t === 'rejectdrop') {
    return 'X';
  }
  if (t === 'pass') {
    return 'P';
  }
  if (t === 'selector' || t === 'urltest' || t === 'fallback' || t === 'loadbalance' || t === 'relay') {
    return 'G';
  }
  return type.length > 0 ? type.substring(0, 2).toUpperCase() : '?';
}

/** Group-type names from concord GroupInfo.type / Clash proxy kinds. */
export function isGroupType(type: string): boolean {
  const t: string = type.toLowerCase();
  return t === 'selector' || t === 'urltest' || t === 'fallback' || t === 'loadbalance' || t === 'relay';
}

/** Subscription traffic summary text, or '' when the provider has none. */
export function formatBytesShort(bytes: number): string {
  if (!isFinite(bytes) || bytes <= 0) {
    return '0 B';
  }
  const units: string[] = ['B', 'KB', 'MB', 'GB', 'TB'];
  let value: number = bytes;
  let idx: number = 0;
  while (value >= 1024 && idx < units.length - 1) {
    value = value / 1024;
    idx++;
  }
  const fixed: string = value >= 100 ? value.toFixed(0) : value.toFixed(1);
  return fixed + ' ' + units[idx];
}

/** True when the ProviderInfo came from a proxy provider (not a rule provider). */
export function isProxyProvider(info: ProviderInfo): boolean {
  // concord ProviderKind is `#[serde(rename_all = "lowercase")]` → "proxy" | "rule".
  return info.type.toLowerCase() === 'proxy';
}
