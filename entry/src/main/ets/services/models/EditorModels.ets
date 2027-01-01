/**
 * WS3b — models shared by the editor page, rule/filter forms and the custom
 * profile builder (ports of FlClash v0.9.7 `models/clash_config.dart` Rule /
 * RuleAction / RuleTarget, `features/form/rule_preset.dart`, `views/config/filters.dart`
 * Filter, and `views/profiles/custom/*`).
 */

// ---------------------------------------------------------------------------
// Editor
// ---------------------------------------------------------------------------

export type EditorLanguage = 'yaml' | 'javascript' | 'json' | 'text';

/** Options accepted by `EditorSession.open(options)`. */
export interface EditorOpenOptions {
  title?: string;
  language?: EditorLanguage;
  text: string;
  readOnly?: boolean;
  lineNumbers?: boolean;
  /** Called with the edited text when the user taps Save. */
  onSave?: (text: string) => void;
  /** Called when the user backs out without saving (after confirming discard). */
  onCancel?: () => void;
}

/** Live editor session created by `EditorSession.open()`. */
export class EditorRequest {
  title: string = '';
  language: EditorLanguage = 'yaml';
  text: string = '';
  readOnly: boolean = false;
  lineNumbers: boolean = true;
  onSave: ((text: string) => void) | null = null;
  onCancel: (() => void) | null = null;
}

// ---------------------------------------------------------------------------
// Rules — mirrors FlClash RuleAction / RuleTarget / Rule
// ---------------------------------------------------------------------------

/** All FlClash `RuleAction` values (enum/enum.dart). */
export const RULE_ACTIONS: string[] = [
  'DOMAIN', 'DOMAIN-SUFFIX', 'DOMAIN-KEYWORD', 'DOMAIN-REGEX', 'DOMAIN-WILDCARD',
  'GEOSITE', 'IP-CIDR', 'IP-CIDR6', 'IP-SUFFIX', 'IP-ASN', 'GEOIP',
  'SRC-GEOIP', 'SRC-IP-ASN', 'SRC-IP-CIDR', 'SRC-IP-SUFFIX',
  'DST-PORT', 'SRC-PORT', 'IN-PORT', 'IN-TYPE', 'IN-USER', 'IN-NAME', 'REMATCH-NAME',
  'PROCESS-PATH', 'PROCESS-PATH-REGEX', 'PROCESS-PATH-WILDCARD',
  'PROCESS-NAME', 'PROCESS-NAME-REGEX', 'PROCESS-NAME-WILDCARD',
  'UID', 'NETWORK', 'DSCP', 'RULE-SET', 'AND', 'OR', 'NOT', 'SUB-RULE', 'MATCH'
];

/** `RuleAction.addedRuleActions` — everything the add-rule form offers. */
export const RULE_ADDED_ACTIONS: string[] = [
  'DOMAIN', 'DOMAIN-SUFFIX', 'DOMAIN-KEYWORD', 'DOMAIN-REGEX', 'DOMAIN-WILDCARD',
  'GEOSITE', 'IP-CIDR', 'IP-CIDR6', 'IP-SUFFIX', 'IP-ASN', 'GEOIP',
  'SRC-GEOIP', 'SRC-IP-ASN', 'SRC-IP-CIDR', 'SRC-IP-SUFFIX',
  'DST-PORT', 'SRC-PORT', 'IN-PORT', 'IN-TYPE', 'IN-USER', 'IN-NAME', 'REMATCH-NAME',
  'PROCESS-PATH', 'PROCESS-PATH-REGEX', 'PROCESS-PATH-WILDCARD',
  'PROCESS-NAME', 'PROCESS-NAME-REGEX', 'PROCESS-NAME-WILDCARD',
  'UID', 'NETWORK', 'DSCP', 'AND', 'OR', 'NOT'
];

/** `RuleActionExt.hasParams` — actions that accept `no-resolve` / `src` params. */
export const RULE_PARAM_ACTIONS: string[] = [
  'GEOIP', 'IP-ASN', 'IP-CIDR', 'IP-CIDR6', 'IP-SUFFIX', 'RULE-SET'
];

/** `RuleActionExt.hasCommaPayload` — payload spans commas up to the target. */
export const RULE_COMMA_PAYLOAD_ACTIONS: string[] = [
  'AND', 'OR', 'NOT', 'SUB-RULE', 'DOMAIN-REGEX', 'PROCESS-NAME-REGEX', 'PROCESS-PATH-REGEX'
];

/** `RuleTarget.ruleTargetNames` (base targets + GLOBAL). */
export const RULE_BASE_TARGETS: string[] = [
  'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'PASS-RULE', 'COMPATIBLE'
];
export const RULE_TARGET_NAMES: string[] = [
  'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'PASS-RULE', 'COMPATIBLE', 'GLOBAL'
];

/** Surge/Loon reject replies accepted by the core (`RuleTarget.rejectReplies`). */
export const RULE_REJECT_REPLIES: string[] = [
  'REJECT-NO-DROP', 'REJECT-TINYGIF', 'REJECT-IMG', 'REJECT-DICT',
  'REJECT-ARRAY', 'REJECT-200', 'REJECT-VIDEO'
];

export function ruleHasParams(action: string): boolean {
  return RULE_PARAM_ACTIONS.indexOf(action) >= 0;
}

export function ruleHasCommaPayload(action: string): boolean {
  return RULE_COMMA_PAYLOAD_ACTIONS.indexOf(action) >= 0;
}

export function isBuiltinRuleTarget(target: string): boolean {
  return RULE_TARGET_NAMES.indexOf(target) >= 0 || RULE_REJECT_REPLIES.indexOf(target) >= 0;
}

/** Mirrors mihomo's newIntRanges: `80`, `80-90`, `/` or `,` between ranges. */
export function parseRuleRanges(payload: string): number[] | null {
  if (payload === '*' || payload === '') {
    return null;
  }
  const segs: string[] = payload.split(',').join('/').split('/');
  if (segs.length > 28) {
    return null;
  }
  const bounds: number[] = [];
  for (let i = 0; i < segs.length; i++) {
    const trimmed: string = segs[i].trim();
    if (trimmed === '') {
      continue;
    }
    const parts: string[] = trimmed.split('-');
    if (parts.length > 2) {
      return null;
    }
    for (let j = 0; j < parts.length; j++) {
      const cleaned: string = parts[j].split('[').join('').split(']').join('').split(' ').join('');
      if (cleaned === '') {
        return null;
      }
      const n: number = Number(cleaned);
      if (isNaN(n) || !isFinite(n) || n < 0 || Math.floor(n) !== n) {
        return null;
      }
      bounds.push(n);
    }
  }
  return bounds.length === 0 ? null : bounds;
}

/** Port of FlClash `Rule` + `RuleExt` (`rawValue`, `payloadError`, `parse`). */
export class RuleDef {
  // The form only models a subset of rule syntax. Preserve untouched imports.
  importedText: string = '';
  importedValue: string = '';
  id: string = '';
  action: string = 'DOMAIN';
  content: string = '';
  target: string = '';
  customExit: boolean = false;
  noResolve: boolean = false;
  src: boolean = false;

  static create(id: string): RuleDef {
    const r = new RuleDef();
    r.id = id;
    r.target = 'DIRECT';
    return r;
  }

  static parse(raw: string, id: string): RuleDef {
    const rule: RuleDef = new RuleDef();
    rule.id = id;
    const parts: string[] = raw.split(',');
    const fields: string[] = [];
    for (let i = 0; i < parts.length; i++) {
      fields.push(parts[i].trim());
    }
    const type: string = fields.length > 0 ? fields[0].toUpperCase() : '';
    if (type === '' || RULE_ACTIONS.indexOf(type) < 0) {
      rule.action = 'DOMAIN';
      rule.target = 'DIRECT';
      return rule;
    }
    rule.action = type;
    if (type === 'MATCH') {
      rule.target = fields.length > 1 ? fields[1] : '';
      return rule;
    }
    if (ruleHasCommaPayload(type)) {
      rule.target = fields.length > 1 ? fields[fields.length - 1] : '';
      if (fields.length > 2) {
        rule.content = fields.slice(1, fields.length - 1).join(',');
      }
    } else {
      rule.content = fields.length > 1 ? fields[1] : '';
      rule.target = fields.length > 2 ? fields[2] : '';
      for (let i = 3; i < fields.length; i++) {
        const p: string = fields[i].toLowerCase();
        if (p === 'no-resolve') {
          rule.noResolve = true;
        }
        if (p === 'src') {
          rule.src = true;
        }
      }
    }
    return rule;
  }

  clone(): RuleDef {
    const r: RuleDef = new RuleDef();
    r.id = this.id;
    r.importedText = this.importedText;
    r.importedValue = this.importedValue;
    r.action = this.action;
    r.content = this.content;
    r.target = this.target;
    r.customExit = this.customExit;
    r.noResolve = this.noResolve;
    r.src = this.src;
    return r;
  }

  realContent(): string {
    return this.action === 'MATCH' ? '' : this.content.trim();
  }

  realTarget(): string {
    return this.target.trim();
  }

  /** FlClash `RuleExt.rawValue`. */
  rawValue(): string {
    const out: string[] = [this.action];
    const content: string = this.realContent();
    if (content !== '') {
      out.push(content);
    }
    const target: string = this.realTarget();
    if (target !== '') {
      out.push(target);
    }
    if (ruleHasParams(this.action)) {
      if (this.src) {
        out.push('src');
      }
      if (this.noResolve) {
        out.push('no-resolve');
      }
    }
    return out.join(',');
  }

  /** FlClash `RuleExt.payloadError`: '', 'network', 'numberRange' or 'dscpRange'. */
  payloadError(): string {
    const payload: string = this.realContent();
    if (payload === '') {
      return '';
    }
    if (this.action === 'NETWORK') {
      const p: string = payload.toLowerCase();
      return p === 'tcp' || p === 'udp' ? '' : 'network';
    }
    if (this.action === 'DST-PORT' || this.action === 'SRC-PORT' ||
      this.action === 'IN-PORT' || this.action === 'UID') {
      return parseRuleRanges(payload) === null ? 'numberRange' : '';
    }
    if (this.action === 'DSCP') {
      const bounds: number[] | null = parseRuleRanges(payload);
      if (bounds === null) {
        return 'numberRange';
      }
      for (let i = 0; i < bounds.length; i++) {
        if (bounds[i] > 63) {
          return 'dscpRange';
        }
      }
      return '';
    }
    return '';
  }
}

/** FlClash `customExitsOf(rules)`. */
export function customExitsOf(rules: RuleDef[]): string[] {
  const out: string[] = [];
  for (let i = 0; i < rules.length; i++) {
    const r: RuleDef = rules[i];
    if (r.customExit && r.realTarget() !== '' && out.indexOf(r.realTarget()) < 0) {
      out.push(r.realTarget());
    }
  }
  return out;
}

/** FlClash `encodeRuleList` (rule -> `- raw` YAML line). */
export function encodeRuleList(rules: RuleDef[]): string {
  let out: string = '';
  for (let i = 0; i < rules.length; i++) {
    out += '- ' + rules[i].rawValue() + '\n';
  }
  return out;
}

// ---------------------------------------------------------------------------
// Rule presets — `features/form/rule_preset.dart` (same order, same rules)
// ---------------------------------------------------------------------------

export class RulePresetDef {
  key: string = '';
  labelKey: string = '';
  rawRules: string[] = [];

  constructor(key: string, labelKey: string, rawRules: string[]) {
    this.key = key;
    this.labelKey = labelKey;
    this.rawRules = rawRules;
  }
}

export const RULE_PRESETS: RulePresetDef[] = [
  new RulePresetDef('blockQuic', 'rulePresetBlockQuic', ['AND,((NETWORK,UDP),(DST-PORT,443)),REJECT-DROP']),
  new RulePresetDef('blockStun', 'rulePresetBlockStun', ['AND,((NETWORK,UDP),(DST-PORT,3478/19302)),REJECT-DROP']),
  new RulePresetDef('blockDot', 'rulePresetBlockDot', ['DST-PORT,853,REJECT']),
  new RulePresetDef('blockLoopback', 'rulePresetBlockLoopback', [
    'IP-CIDR,127.0.0.0/8,REJECT,no-resolve',
    'IP-CIDR,0.0.0.0/32,REJECT,no-resolve',
    'IP-CIDR6,::1/128,REJECT,no-resolve',
    'IP-CIDR6,::/128,REJECT,no-resolve',
    'AND,((IN-TYPE,TUN),(DST-PORT,853)),REJECT'
  ]),
  new RulePresetDef('lanDirect', 'rulePresetLanDirect', [
    'GEOSITE,private,DIRECT',
    'GEOIP,LAN,DIRECT,no-resolve'
  ]),
  new RulePresetDef('systemServicesDirect', 'rulePresetSystemServicesDirect', [
    'GEOSITE,apple,DIRECT',
    'GEOSITE,microsoft,DIRECT'
  ]),
  new RulePresetDef('bittorrentDirect', 'rulePresetBittorrentDirect', [
    'GEOSITE,category-public-tracker,DIRECT',
    'GEOSITE,category-pt,DIRECT',
    'PROCESS-NAME-REGEX,(?i)^(qbittorrent|transmission.*|deluge.*|aria2c|motrix|utorrent|bitcomet)(\\.exe)?$,DIRECT'
  ])
];

// ---------------------------------------------------------------------------
// Rule form session
// ---------------------------------------------------------------------------

export interface RuleFormOpenOptions {
  title?: string;
  /** Existing added rules to edit (copied). */
  rules?: RuleDef[];
  /**
   * Outbound targets offered by the target picker: proxy groups, proxy names,
   * rule providers (or `rule.list` targets when the core is connected).
   * Built-in targets (DIRECT / REJECT / ... / GLOBAL) are appended automatically.
   */
  targets?: string[];
  /** Called with the edited list when the user saves. */
  onSave?: (rules: RuleDef[]) => void;
}

export class RuleFormRequest {
  title: string = '';
  rules: RuleDef[] = [];
  targets: string[] = [];
  onSave: ((rules: RuleDef[]) => void) | null = null;
}

// ---------------------------------------------------------------------------
// Filters — FlClash `Filter {label, regex}` + `features/form/filter.dart`
// ---------------------------------------------------------------------------

export interface FilterFormOpenOptions {
  title?: string;
  filters?: FilterDef[];
  onSave?: (filters: FilterDef[]) => void;
}

export class FilterFormRequest {
  title: string = '';
  filters: FilterDef[] = [];
  onSave: ((filters: FilterDef[]) => void) | null = null;
}

export class FilterDef {
  label: string = '';
  regex: string = '';

  constructor(label: string, regex: string) {
    this.label = label;
    this.regex = regex;
  }

  clone(): FilterDef {
    return new FilterDef(this.label, this.regex);
  }
}

/** JSON shape of a stored filter (per-profile ProfileMeta.filters). */
export interface FilterDefJson {
  label?: string;
  regex?: string;
}

/** mihomo splits `filter` / `exclude-filter` on backticks (filter.dart). */
export function filterParts(value: string): string[] {
  const out: string[] = [];
  const parts: string[] = value.split('`');
  for (let i = 0; i < parts.length; i++) {
    if (parts[i] !== '') {
      out.push(parts[i]);
    }
  }
  return out;
}

export function joinFilterParts(parts: string[]): string {
  return parts.length === 0 ? '' : parts.join('`');
}

/** `FilterExt.isAppliedTo`: every part of this filter is present in `value`. */
export function filterAppliesTo(filterRegex: string, value: string): boolean {
  const own: string[] = filterParts(filterRegex);
  const parts: string[] = filterParts(value);
  if (own.length === 0) {
    return false;
  }
  for (let i = 0; i < own.length; i++) {
    if (parts.indexOf(own[i]) < 0) {
      return false;
    }
  }
  return true;
}

/** Client-side sanity test of one filter regex against a sample string. */
export function filterMatchesSample(filterRegex: string, sample: string): boolean {
  const own: string[] = filterParts(filterRegex);
  if (own.length === 0) {
    return false;
  }
  for (let i = 0; i < own.length; i++) {
    try {
      const re: RegExp = new RegExp(own[i]);
      if (re.test(sample)) {
        return true;
      }
    } catch (err) {
      // invalid regex — treated as non-match
    }
  }
  return false;
}

// ---------------------------------------------------------------------------
// Custom profile builder — FlClash `views/profiles/custom/*`
// ---------------------------------------------------------------------------

/** One proxy node in the custom profile builder (a Clash proxy definition map). */
export class CustomProxyDef {
  id: string = '';
  fields: Map<string, Object> = new Map<string, Object>();

  set(key: string, value: Object): void {
    this.fields.set(key, value);
  }

  getString(key: string): string {
    const v: Object | undefined = this.fields.get(key);
    if (v === undefined || v === null) {
      return '';
    }
    return typeof v === 'string' ? v as string : String(v);
  }

  getNumber(key: string, fallback: number): number {
    const v: Object | undefined = this.fields.get(key);
    if (v === undefined || v === null) {
      return fallback;
    }
    if (typeof v === 'number') {
      return v as number;
    }
    const n: number = Number(String(v));
    return isNaN(n) ? fallback : n;
  }

  name(): string {
    return this.getString('name');
  }

  type(): string {
    return this.getString('type');
  }

  server(): string {
    return this.getString('server');
  }

  port(): string {
    return this.getString('port');
  }

  clone(): CustomProxyDef {
    const c: CustomProxyDef = new CustomProxyDef();
    c.id = this.id;
    this.fields.forEach((v: Object, k: string) => {
      c.fields.set(k, v);
    });
    return c;
  }
}

export type ProxyGroupKind = 'select' | 'url-test' | 'fallback' | 'load-balance' | 'relay';

export const PROXY_GROUP_KINDS: string[] = ['select', 'url-test', 'fallback', 'load-balance', 'relay'];

export class CustomGroupDef {
  icon: string = '';
  extraFields: Map<string, Object> = new Map<string, Object>();
  // Preserve explicit health settings even on select groups.
  healthKeys: string[] = [];

  name: string = '';
  type: string = 'select';
  /** Proxies-list entries: proxy names, group names or built-in targets. */
  members: string[] = [];
  /** Proxy provider names (`use:`). */
  use: string[] = [];
  url: string = 'http://www.gstatic.com/generate_204';
  interval: number = 300;
  timeout: number = 5000;
  lazy: boolean = true;

  clone(): CustomGroupDef {
    const g: CustomGroupDef = new CustomGroupDef();
    g.icon = this.icon;
    g.healthKeys = this.healthKeys.slice();
    this.extraFields.forEach((value: Object, key: string) => {
      g.extraFields.set(key, value);
    });
    g.name = this.name;
    g.type = this.type;
    g.members = this.members.slice();
    g.use = this.use.slice();
    g.url = this.url;
    g.interval = this.interval;
    g.timeout = this.timeout;
    g.lazy = this.lazy;
    return g;
  }
}

export class CustomProviderDef {
  extraYaml: string[] = [];
  /** 'proxy' | 'rule' */
  kind: string = 'proxy';
  name: string = '';
  /** 'http' | 'file' | 'inline' */
  type: string = 'http';
  /** rule providers only: 'domain' | 'ipcidr' | 'classical' */
  behavior: string = 'classical';
  /** rule providers only: 'yaml' | 'text' | 'mrs' */
  format: string = 'yaml';
  url: string = '';
  path: string = '';
  interval: number = 86400;
  proxy: string = '';
  payload: string[] = [];

  clone(): CustomProviderDef {
    const p: CustomProviderDef = new CustomProviderDef();
    p.extraYaml = this.extraYaml.slice();
    p.kind = this.kind;
    p.name = this.name;
    p.type = this.type;
    p.behavior = this.behavior;
    p.format = this.format;
    p.url = this.url;
    p.path = this.path;
    p.interval = this.interval;
    p.proxy = this.proxy;
    p.payload = this.payload.slice();
    return p;
  }
}

/**
 * Dialer options for one proxy node (FlClash custom profile "dialers"):
 * serialized straight into the proxy definition as `dialer-proxy`,
 * `interface-name`, `routing-mark`, `mptcp`.
 */
export class CustomDialerDef {
  /** Proxy name this dialer applies to. */
  proxy: string = '';
  dialerProxy: string = '';
  interfaceName: string = '';
  routingMark: number = 0;
  mptcp: boolean = false;

  clone(): CustomDialerDef {
    const d: CustomDialerDef = new CustomDialerDef();
    d.proxy = this.proxy;
    d.dialerProxy = this.dialerProxy;
    d.interfaceName = this.interfaceName;
    d.routingMark = this.routingMark;
    d.mptcp = this.mptcp;
    return d;
  }
}

export class CustomProfileDraft {
  dns: Record<string, Object> = {};
  parseError: boolean = false;
  extraYaml: string[] = [];
  id: string = '';
  name: string = '';
  proxies: CustomProxyDef[] = [];
  groups: CustomGroupDef[] = [];
  rules: RuleDef[] = [];
  proxyProviders: CustomProviderDef[] = [];
  ruleProviders: CustomProviderDef[] = [];
  dialers: CustomDialerDef[] = [];

  clone(): CustomProfileDraft {
    const d: CustomProfileDraft = new CustomProfileDraft();
    d.dns = JSON.parse(JSON.stringify(this.dns)) as Record<string, Object>;
    d.parseError = this.parseError;
    d.extraYaml = this.extraYaml.slice();
    d.id = this.id;
    d.name = this.name;
    for (let i = 0; i < this.proxies.length; i++) {
      d.proxies.push(this.proxies[i].clone());
    }
    for (let i = 0; i < this.groups.length; i++) {
      d.groups.push(this.groups[i].clone());
    }
    for (let i = 0; i < this.rules.length; i++) {
      d.rules.push(this.rules[i].clone());
    }
    for (let i = 0; i < this.proxyProviders.length; i++) {
      d.proxyProviders.push(this.proxyProviders[i].clone());
    }
    for (let i = 0; i < this.ruleProviders.length; i++) {
      d.ruleProviders.push(this.ruleProviders[i].clone());
    }
    for (let i = 0; i < this.dialers.length; i++) {
      d.dialers.push(this.dialers[i].clone());
    }
    return d;
  }
}

export class SaveProfileResult {
  ok: boolean = false;
  id: string = '';
  path: string = '';
  error: string = '';

  constructor(ok: boolean, id: string, path: string, error: string) {
    this.ok = ok;
    this.id = id;
    this.path = path;
    this.error = error;
  }
}
