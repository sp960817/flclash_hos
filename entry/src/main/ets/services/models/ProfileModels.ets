/**
 * Profile / subscription DTOs (WS3 — FlClash v0.9.7 `lib/models/profile.dart` +
 * concord pin `profile.inspect` / `profile.preview` / `convert.*` shapes).
 *
 * Pure data + parsers (no HarmonyOS imports) so the protocol and formatting can
 * be checked without a device.
 */
import { asRecord, asObjectArray, recBool, recNum, recOptNum, recOptStr, recStr, recStrArray } from './CoreModels';
import { FilterDefJson } from './EditorModels';

// ---- subscription-userinfo header -----------------------------------------

export interface SubscriptionInfoJson {
  upload: number;
  download: number;
  total: number;
  expire: number;
}

/** FlClash `SubscriptionInfo` (`upload/download/total/expire`, bytes / unix seconds). */
export class SubscriptionInfo {
  upload: number = 0;
  download: number = 0;
  total: number = 0;
  expire: number = 0;

  /** `SubscriptionInfo.formHString`: `upload=1; download=2; total=3; expire=4`. */
  static parse(header: string | null | undefined): SubscriptionInfo {
    const info: SubscriptionInfo = new SubscriptionInfo();
    if (header === null || header === undefined || header === '') {
      return info;
    }
    const fields: string[] = header.split(';');
    for (const field of fields) {
      const sep: number = field.indexOf('=');
      if (sep < 0) {
        continue;
      }
      const key: string = field.substring(0, sep).trim().toLowerCase();
      const value: number = SubscriptionInfo.parseCount(field.substring(sep + 1).trim());
      if (Number.isNaN(value)) {
        continue;
      }
      if (key === 'upload') {
        info.upload = value;
      } else if (key === 'download') {
        info.download = value;
      } else if (key === 'total') {
        info.total = value;
      } else if (key === 'expire') {
        info.expire = value;
      }
    }
    return info;
  }

  /** int.tryParse then double.tryParse().truncate(); NaN when neither parses. */
  private static parseCount(raw: string): number {
    if (raw === '') {
      return NaN;
    }
    const direct: number = Number(raw);
    if (!Number.isNaN(direct) && isFinite(direct)) {
      return Math.trunc(direct);
    }
    return NaN;
  }

  static fromJson(json: SubscriptionInfoJson | null | undefined): SubscriptionInfo | null {
    if (json === null || json === undefined) {
      return null;
    }
    const info: SubscriptionInfo = new SubscriptionInfo();
    info.upload = json.upload !== undefined ? json.upload : 0;
    info.download = json.download !== undefined ? json.download : 0;
    info.total = json.total !== undefined ? json.total : 0;
    info.expire = json.expire !== undefined ? json.expire : 0;
    return info;
  }

  toJson(): SubscriptionInfoJson {
    const out: SubscriptionInfoJson = {
      upload: this.upload,
      download: this.download,
      total: this.total,
      expire: this.expire
    };
    return out;
  }

  used(): number {
    return this.upload + this.download;
  }

  /** 0..1 used ratio, or -1 when the subscription gives no total. */
  ratio(): number {
    if (this.total <= 0) {
      return -1;
    }
    const r: number = this.used() / this.total;
    if (r < 0) {
      return 0;
    }
    if (r > 1) {
      return 1;
    }
    return r;
  }

  /** Expire timestamp in ms, or 0 when unset. */
  expireMs(): number {
    return this.expire > 0 ? this.expire * 1000 : 0;
  }
}

// ---- per-profile extended metadata (WS3 owns; persisted next to AppStore's profiles.json) ----

export interface ProfileMetaJson {
  autoUpdate?: boolean;
  autoUpdateIntervalMinutes?: number;
  useGlobalRules?: boolean;
  trustInbounds?: boolean;
  scriptPath?: string;
  providersPath?: string;
  subscriptionInfo?: SubscriptionInfoJson | null;
  lastUpdateMs?: number;
  /** Label override edited via profile_edit ('' = AppStore's name wins). */
  label?: string;
  /** URL override edited via profile_edit ('' = AppStore's url wins). */
  url?: string;
  /** Age secret key for age-encrypted profiles ('' = none). */
  ageSecretKey?: string;
  /** Script-library id bound to the profile ('' = none; legacy scriptPath still honoured). */
  scriptId?: string;
  /** Added rules (raw rule strings, edited via rule_form). */
  addedRules?: string[];
  /** Request filters ({label, regex}, edited via filter_form). */
  filters?: FilterDefJson[];
}

export const DEFAULT_AUTO_UPDATE_MINUTES: number = 1440;

/** Extended per-profile settings FlClash keeps on `Profile` beyond AppStore's ProfileItem. */
export class ProfileMeta {
  autoUpdate: boolean = true;
  autoUpdateIntervalMinutes: number = DEFAULT_AUTO_UPDATE_MINUTES;
  /** Only meaningful for remote subscriptions: allow the profile's own inbounds. */
  useGlobalRules: boolean = true;
  trustInbounds: boolean = false;
  /** Absolute path of the bound script file ('' = none). */
  scriptPath: string = '';
  /** Absolute path of the profile's providers override file ('' = none). */
  providersPath: string = '';
  subscriptionInfo: SubscriptionInfo | null = null;
  /** Last successful update (ms); 0 = fall back to ProfileItem.updatedAt. */
  lastUpdateMs: number = 0;
  /** Label override (renamed profile); '' = use AppStore's ProfileItem.name. */
  label: string = '';
  /** URL override (edited subscription link); '' = use AppStore's ProfileItem.url. */
  url: string = '';
  /** Age secret key (age-encrypted profiles); '' = none. */
  ageSecretKey: string = '';
  /** Script-library script bound to this profile ('' = none). */
  scriptId: string = '';
  /** Added rules (raw rule strings, edited via rule_form). */
  addedRules: string[] = [];
  /** Request filters (edited via filter_form). */
  filters: FilterDefJson[] = [];

  toJson(): ProfileMetaJson {
    const filters: FilterDefJson[] = [];
    for (let i = 0; i < this.filters.length; i++) {
      const f: FilterDefJson = this.filters[i];
      const item: FilterDefJson = {
        label: f.label !== undefined ? f.label : '',
        regex: f.regex !== undefined ? f.regex : ''
      };
      filters.push(item);
    }
    const out: ProfileMetaJson = {
      autoUpdate: this.autoUpdate,
      autoUpdateIntervalMinutes: this.autoUpdateIntervalMinutes,
      useGlobalRules: this.useGlobalRules,
      trustInbounds: this.trustInbounds,
      scriptPath: this.scriptPath,
      providersPath: this.providersPath,
      subscriptionInfo: this.subscriptionInfo !== null ? this.subscriptionInfo.toJson() : null,
      lastUpdateMs: this.lastUpdateMs,
      label: this.label,
      url: this.url,
      ageSecretKey: this.ageSecretKey,
      scriptId: this.scriptId,
      addedRules: this.addedRules.slice(),
      filters: filters
    };
    return out;
  }

  static fromJson(json: ProfileMetaJson | null | undefined): ProfileMeta {
    const meta: ProfileMeta = new ProfileMeta();
    if (json === null || json === undefined) {
      return meta;
    }
    meta.autoUpdate = json.autoUpdate !== undefined ? json.autoUpdate : true;
    meta.autoUpdateIntervalMinutes = json.autoUpdateIntervalMinutes !== undefined
      ? json.autoUpdateIntervalMinutes : DEFAULT_AUTO_UPDATE_MINUTES;
    meta.useGlobalRules = json.useGlobalRules !== false;
    meta.trustInbounds = json.trustInbounds !== undefined ? json.trustInbounds : false;
    meta.scriptPath = json.scriptPath !== undefined ? json.scriptPath : '';
    meta.providersPath = json.providersPath !== undefined ? json.providersPath : '';
    meta.subscriptionInfo = SubscriptionInfo.fromJson(json.subscriptionInfo);
    meta.lastUpdateMs = json.lastUpdateMs !== undefined ? json.lastUpdateMs : 0;
    meta.label = json.label !== undefined ? json.label : '';
    meta.url = json.url !== undefined ? json.url : '';
    meta.ageSecretKey = json.ageSecretKey !== undefined ? json.ageSecretKey : '';
    meta.scriptId = json.scriptId !== undefined ? json.scriptId : '';
    if (json.addedRules !== undefined && Array.isArray(json.addedRules)) {
      const rawRules: string[] = json.addedRules as string[];
      for (let i = 0; i < rawRules.length; i++) {
        if (typeof rawRules[i] !== 'string') {
          continue;
        }
        const raw: string = (rawRules[i] as string).trim();
        if (raw !== '') {
          meta.addedRules.push(raw);
        }
      }
    }
    if (json.filters !== undefined && Array.isArray(json.filters)) {
      const rawFilters: FilterDefJson[] = json.filters as FilterDefJson[];
      for (let i = 0; i < rawFilters.length; i++) {
        const raw: FilterDefJson | null | undefined = rawFilters[i];
        if (raw === null || raw === undefined) {
          continue;
        }
        const label: string = raw.label !== undefined ? raw.label : '';
        const regex: string = raw.regex !== undefined ? raw.regex : '';
        if (label !== '' || regex !== '') {
          const entry: FilterDefJson = { label: label, regex: regex };
          meta.filters.push(entry);
        }
      }
    }
    return meta;
  }
}

// ---- script library (T6 — FlClash `views/config/scripts.dart` + Script) ----

export interface ScriptEntryJson {
  id?: string;
  name?: string;
  url?: string;
  path?: string;
  lastUpdateMs?: number;
}

/** One entry of the global script library (local file or remote URL + cached file). */
export class ScriptEntry {
  id: string = '';
  name: string = '';
  /** Remote script URL ('' = local script). */
  url: string = '';
  /** Absolute path of the cached script file under `<filesDir>/scripts/`. */
  path: string = '';
  lastUpdateMs: number = 0;

  isRemote(): boolean {
    return this.url !== '';
  }

  toJson(): ScriptEntryJson {
    const out: ScriptEntryJson = {
      id: this.id,
      name: this.name,
      url: this.url,
      path: this.path,
      lastUpdateMs: this.lastUpdateMs
    };
    return out;
  }

  static fromJson(json: ScriptEntryJson | null | undefined): ScriptEntry {
    const s: ScriptEntry = new ScriptEntry();
    if (json === null || json === undefined) {
      return s;
    }
    s.id = json.id !== undefined ? json.id : '';
    s.name = json.name !== undefined ? json.name : '';
    s.url = json.url !== undefined ? json.url : '';
    s.path = json.path !== undefined ? json.path : '';
    s.lastUpdateMs = json.lastUpdateMs !== undefined ? json.lastUpdateMs : 0;
    return s;
  }
}

// ---- icon sets (T4 — FlClash `views/config/icon_sets.dart`, App-local) ----

export interface IconSetIconJson {
  name?: string;
  url?: string;
}

export interface IconSetJson {
  id?: string;
  name?: string;
  url?: string;
  icons?: IconSetIconJson[];
  lastUpdateMs?: number;
}

export class IconSetIcon {
  name: string = '';
  url: string = '';

  toJson(): IconSetIconJson {
    const out: IconSetIconJson = { name: this.name, url: this.url };
    return out;
  }
}

/**
 * An icon gallery (`{name, icons:[{name, url}]}`, Quantumult X / Loon format).
 * FlClash keeps these in its local database for the UI — they are not part of
 * the core config, so this is stored on device only.
 */
export class IconSet {
  id: string = '';
  name: string = '';
  /** Remote gallery URL ('' = local). */
  url: string = '';
  icons: IconSetIcon[] = [];
  lastUpdateMs: number = 0;

  isRemote(): boolean {
    return this.url !== '';
  }

  toJson(): IconSetJson {
    const icons: IconSetIconJson[] = [];
    for (let i = 0; i < this.icons.length; i++) {
      icons.push(this.icons[i].toJson());
    }
    const out: IconSetJson = {
      id: this.id,
      name: this.name,
      url: this.url,
      icons: icons,
      lastUpdateMs: this.lastUpdateMs
    };
    return out;
  }

  static fromJson(json: IconSetJson | null | undefined): IconSet {
    const s: IconSet = new IconSet();
    if (json === null || json === undefined) {
      return s;
    }
    s.id = json.id !== undefined ? json.id : '';
    s.name = json.name !== undefined ? json.name : '';
    s.url = json.url !== undefined ? json.url : '';
    s.lastUpdateMs = json.lastUpdateMs !== undefined ? json.lastUpdateMs : 0;
    if (json.icons !== undefined && Array.isArray(json.icons)) {
      const raw: IconSetIconJson[] = json.icons as IconSetIconJson[];
      for (let i = 0; i < raw.length; i++) {
        const it = raw[i];
        if (it === null || it === undefined) {
          continue;
        }
        const icon: IconSetIcon = new IconSetIcon();
        icon.name = it.name !== undefined ? it.name : '';
        icon.url = it.url !== undefined ? it.url : '';
        if (icon.url !== '') {
          s.icons.push(icon);
        }
      }
    }
    return s;
  }
}

function isHttpIconUrl(url: string): boolean {
  const lower: string = url.trim().toLowerCase();
  return lower.startsWith('http://') || lower.startsWith('https://');
}

function iconNameFromUrl(url: string): string {
  const slash: number = url.lastIndexOf('/');
  const raw: string = slash >= 0 ? url.substring(slash + 1) : url;
  const query: number = raw.indexOf('?');
  const name: string = query >= 0 ? raw.substring(0, query) : raw;
  return name !== '' ? name : url;
}

/**
 * Parses an icon gallery JSON (`{name?, icons:[{name?, url}]}`) like FlClash
 * `parseIconSet`. Returns null when the content is not a valid icon set.
 */
export function parseIconSet(content: string): IconSet | null {
  let doc: Object | null = null;
  try {
    doc = JSON.parse(content) as Object;
  } catch (err) {
    return null;
  }
  const rec = asRecord(doc);
  if (rec === null) {
    return null;
  }
  const rawIcons = rec['icons'];
  if (rawIcons === undefined || !Array.isArray(rawIcons)) {
    return null;
  }
  const seen: Set<string> = new Set<string>();
  const icons: IconSetIcon[] = [];
  const list: Object[] = rawIcons as Object[];
  for (let i = 0; i < list.length; i++) {
    const item = asRecord(list[i]);
    if (item === null) {
      continue;
    }
    const urlVal = item['url'];
    if (typeof urlVal !== 'string') {
      continue;
    }
    const url: string = (urlVal as string).trim();
    if (!isHttpIconUrl(url) || seen.has(url)) {
      continue;
    }
    seen.add(url);
    const icon: IconSetIcon = new IconSetIcon();
    const nameVal = item['name'];
    const nm: string = typeof nameVal === 'string' ? (nameVal as string).trim() : '';
    icon.name = nm !== '' ? nm : iconNameFromUrl(url);
    icon.url = url;
    icons.push(icon);
  }
  if (icons.length === 0) {
    return null;
  }
  const set: IconSet = new IconSet();
  const nameVal = rec['name'];
  set.name = typeof nameVal === 'string' ? (nameVal as string).trim() : '';
  set.icons = icons;
  return set;
}

export class ProfilesMetaFile {
  globalRules: string[] = [];
  selectedId: string = '';
  order: string[] = [];
  items: Record<string, ProfileMetaJson> = {};
  /** Global script library (T6). */
  scripts: ScriptEntryJson[] = [];
  /** Global icon sets (T4). */
  iconSets: IconSetJson[] = [];
}

// ---- profile.inspect --------------------------------------------------------

export class ProfileInspect {
  config: Object | null = null;
  digest: string = '';
  matchRules: string[] = [];
  proxies: number = 0;
  proxyGroups: number = 0;
  rules: number = 0;

  static parse(result: Object | null): ProfileInspect | null {
    const rec = asRecord(result);
    if (rec === null) {
      return null;
    }
    const out: ProfileInspect = new ProfileInspect();
    out.config = rec['config'] !== undefined ? rec['config'] : null;
    out.digest = recStr(rec, 'digest', '');
    out.matchRules = recStrArray(rec, 'matchRules');
    out.proxies = recNum(rec, 'proxies', 0);
    out.proxyGroups = recNum(rec, 'proxyGroups', 0);
    out.rules = recNum(rec, 'rules', 0);
    return out;
  }
}

// ---- profile.preview --------------------------------------------------------

export interface OutboundRef {
  name: string;
  type: string;
}

export interface SectionPreview {
  name: string;
  value: Object | null;
  error: string;
}

export class ComposeReport {
  inbounds: number = 0;
  removed: string[] = [];
  hostEffects: string[] = [];
  unresolved: string[] = [];

  static parse(value: Object | null | undefined): ComposeReport {
    const out: ComposeReport = new ComposeReport();
    const rec = asRecord(value);
    if (rec === null) {
      return out;
    }
    out.inbounds = recNum(rec, 'inbounds', 0);
    out.removed = recStrArray(rec, 'removed');
    out.hostEffects = recStrArray(rec, 'hostEffects');
    out.unresolved = recStrArray(rec, 'unresolved');
    return out;
  }
}

export class ProfilePreview {
  proxies: OutboundRef[] = [];
  proxyGroups: OutboundRef[] = [];
  rules: number = 0;
  matchRules: string[] = [];
  sections: SectionPreview[] = [];
  report: ComposeReport = new ComposeReport();
  document: string = '';
  digest: string = '';

  static parse(result: Object | null): ProfilePreview | null {
    const rec = asRecord(result);
    if (rec === null) {
      return null;
    }
    const out: ProfilePreview = new ProfilePreview();
    out.proxies = ProfilePreview.parseRefs(rec['proxies']);
    out.proxyGroups = ProfilePreview.parseRefs(rec['proxyGroups']);
    out.rules = recNum(rec, 'rules', 0);
    out.matchRules = recStrArray(rec, 'matchRules');
    out.report = ComposeReport.parse(rec['report']);
    out.document = recOptStr(rec, 'document') ?? '';
    out.digest = recOptStr(rec, 'digest') ?? '';
    out.sections = ProfilePreview.parseSections(rec['sections']);
    return out;
  }

  private static parseRefs(value: Object | null | undefined): OutboundRef[] {
    const out: OutboundRef[] = [];
    const items: Object[] = asObjectArray(value);
    for (const item of items) {
      const rec = asRecord(item);
      if (rec === null) {
        continue;
      }
      out.push({ name: recStr(rec, 'name', ''), type: recStr(rec, 'type', '') });
    }
    return out;
  }

  private static parseSections(value: Object | null | undefined): SectionPreview[] {
    const out: SectionPreview[] = [];
    const rec = asRecord(value);
    if (rec === null) {
      return out;
    }
    const keys: string[] = Object.keys(rec);
    for (const key of keys) {
      const item = asRecord(rec[key]);
      const section: SectionPreview = {
        name: key,
        value: item !== null && item['value'] !== undefined ? item['value'] : null,
        error: ''
      };
      if (item !== null) {
        const issue = asRecord(item['error']);
        if (issue !== null) {
          section.error = recStr(issue, 'message', '');
        }
      }
      out.push(section);
    }
    return out;
  }
}

// ---- config.validate --------------------------------------------------------

export interface ConfigIssue {
  message: string;
  path: string;
}

export function parseValidateIssues(result: Object | null): ConfigIssue[] {
  const out: ConfigIssue[] = [];
  const rec = asRecord(result);
  if (rec === null) {
    return out;
  }
  const items: Object[] = asObjectArray(rec['issues']);
  for (const item of items) {
    const ir = asRecord(item);
    if (ir === null) {
      continue;
    }
    out.push({ message: recStr(ir, 'message', ''), path: recStr(ir, 'path', '') });
  }
  return out;
}

// ---- provider.list ----------------------------------------------------------

export interface ProviderInfo {
  loadError: string;
  name: string;
  /** 'proxy' | 'rule' */
  type: string;
  vehicleType: string;
  count: number;
  path: string;
  updatedAt: number;
  hasSubscriptionInfo: boolean;
  subscriptionInfo: SubscriptionInfo | null;
  behavior: string;
  format: string;
}

export function parseProviderList(result: Object | null): ProviderInfo[] {
  const out: ProviderInfo[] = [];
  const rec = asRecord(result);
  if (rec === null) {
    return out;
  }
  const items: Object[] = asObjectArray(rec['providers']);
  for (const item of items) {
    const p = asRecord(item);
    if (p === null) {
      continue;
    }
    let subInfo: SubscriptionInfo | null = null;
    const subRec = asRecord(p['subscriptionInfo']);
    if (subRec !== null) {
      const info: SubscriptionInfo = new SubscriptionInfo();
      info.upload = recNum(subRec, 'upload', 0);
      info.download = recNum(subRec, 'download', 0);
      info.total = recNum(subRec, 'total', 0);
      info.expire = recNum(subRec, 'expire', 0);
      subInfo = info;
    }
    out.push({
      name: recStr(p, 'name', ''),
      type: recStr(p, 'type', ''),
      loadError: recOptStr(p, 'loadError') ?? '',
      vehicleType: recStr(p, 'vehicleType', ''),
      count: recNum(p, 'count', 0),
      path: recStr(p, 'path', ''),
      updatedAt: recOptNum(p, 'updatedAt') ?? 0,
      hasSubscriptionInfo: subInfo !== null,
      subscriptionInfo: subInfo,
      behavior: recOptStr(p, 'behavior') ?? '',
      format: recOptStr(p, 'format') ?? ''
    });
  }
  return out;
}

// ---- ruleSet.inspect / ruleSet.dump ----------------------------------------

export class RuleSetInfo {
  behavior: string = '';
  format: string = '';

  static parse(result: Object | null): RuleSetInfo | null {
    const rec = asRecord(result);
    if (rec === null) {
      return null;
    }
    const out: RuleSetInfo = new RuleSetInfo();
    out.behavior = recStr(rec, 'behavior', '');
    out.format = recStr(rec, 'format', '');
    return out;
  }
}

// ---- share link detection (FlClash `link.isShareLink`) ---------------------

const SHARE_LINK_SCHEMES: string[] = [
  'vmess://', 'vless://', 'ss://', 'ssr://', 'trojan://', 'hysteria://', 'hysteria2://',
  'hy2://', 'tuic://', 'wireguard://', 'socks://', 'socks5://', 'anytls://', 'naive://',
  'naive+https://', 'naive+http://', 'snell://', 'ssh://', 'juicity://', 'mieru://'
];

export function isShareLink(line: string): boolean {
  const lower: string = line.trim().toLowerCase();
  for (const scheme of SHARE_LINK_SCHEMES) {
    if (lower.startsWith(scheme)) {
      return true;
    }
  }
  return false;
}

export function isHttpUrl(line: string): boolean {
  const lower: string = line.trim().toLowerCase();
  return lower.startsWith('http://') || lower.startsWith('https://');
}

/** Best-effort label from a subscription URL host (FlClash `defaultLabel`). */
export function defaultLabelForUrl(url: string): string {
  const trimmed: string = url.trim();
  const schemeEnd: number = trimmed.indexOf('://');
  if (schemeEnd < 0) {
    return trimmed;
  }
  const rest: string = trimmed.substring(schemeEnd + 3);
  let end: number = rest.length;
  const slash: number = rest.indexOf('/');
  const query: number = rest.indexOf('?');
  if (slash >= 0 && slash < end) {
    end = slash;
  }
  if (query >= 0 && query < end) {
    end = query;
  }
  return rest.substring(0, end);
}

/** Pretty byte size (FlClash `traffic.show` style: B / KB / MB / GB / TB). */
export function formatTraffic(bytes: number): string {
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
  return (idx === 0 ? value.toFixed(0) : value.toFixed(2)) + ' ' + units[idx];
}

export function formatDateTime(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const d: Date = new Date(ms);
  const pad = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
  return d.getFullYear().toString() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + ' '
    + pad(d.getHours()) + ':' + pad(d.getMinutes());
}

/** "3h ago" / date for the last update line. */
export function formatAgo(ms: number, now: number): string {
  if (ms <= 0) {
    return '';
  }
  const diff: number = now - ms;
  if (diff < 60000) {
    return '<1m';
  }
  const minutes: number = Math.floor(diff / 60000);
  if (minutes < 60) {
    return minutes.toString() + 'm';
  }
  const hours: number = Math.floor(minutes / 60);
  if (hours < 24) {
    return hours.toString() + 'h';
  }
  const days: number = Math.floor(hours / 24);
  if (days < 30) {
    return days.toString() + 'd';
  }
  return formatDateTime(ms);
}

/** Days left until `expireMs` (0 when expired/unset). */
export function daysLeft(expireMs: number, now: number): number {
  if (expireMs <= now) {
    return 0;
  }
  return Math.ceil((expireMs - now) / 86400000);
}
