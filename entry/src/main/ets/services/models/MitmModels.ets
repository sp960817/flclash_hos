/**
 * MITM DTOs + pure parsers (WS7).
 *
 * Mirrors concord @ c6d556a schema/api.json `$defs/Mitm*` (wire field names are
 * exactly what the schema lists: camelCase for module views/statuses,
 * kebab-case for the capture DTOs like `request-size`, `status-class`,
 * `not-before`). PURE: no HarmonyOS imports, no globals.
 *
 * RPC envelopes (crates/api/src/control/mitm.rs):
 *   mitm.certificate          -> {certificate: MitmCertificateInfo | null}
 *   mitm.generateCertificate  -> {certificate: MitmCertificateInfo}
 *   mitm.issueCertificate     -> {pem}                     params {host}
 *   mitm.validate             -> MitmValidateResult        params {config}
 *   mitm.readModule           -> MitmModuleView            params {text, arguments, attachments, language}
 *   mitm.moduleStatus         -> {modules: MitmModuleStatus[]}
 *   mitm.fetchModule          -> {}                        params {name?}
 *   mitm.runScript            -> {result: MitmScriptOutput} params {name}
 *   mitm.exchanges            -> {result: MitmExchangeList} params {connection}
 *   mitm.query                -> MitmQueryAnswer           params {filter, before?, limit?, since?, facets?, rateFrom?}
 *   mitm.exchange             -> {result: MitmExchange|null} params {id}
 *   mitm.body                 -> {result: MitmBody|null}   params {id, response}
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
// Locally persisted MITM preferences (written over the active profile's `mitm`
// section with a compose recipe patch; see services/MitmApi.ets).
// ---------------------------------------------------------------------------

/** One installed module: spec.name + `path` relative to `<home>/mitm`. */
export class MitmModuleSpec {
  name: string = '';
  path: string = '';
  enabled: boolean = true;
}

/** The `mitm` section the user set from the MITM page (FlClash patchClashConfig.mitm). */
export class MitmPrefs {
  enable: boolean = false;
  capture: boolean = true;
  captureEntries: number = 2000;
  hostname: string[] = [];
  skipServerCertVerify: boolean = false;
  autoQuicBlock: boolean = true;
  h2: boolean = false;
  decryptUntrusted: boolean = true;
  modules: MitmModuleSpec[] = [];
}

export function parseMitmPrefs(value: Object | null): MitmPrefs {
  const rec = asRecord(value);
  const prefs: MitmPrefs = new MitmPrefs();
  if (rec === null) {
    return prefs;
  }
  prefs.enable = recBool(rec, 'enable', false);
  prefs.capture = recBool(rec, 'capture', true);
  prefs.captureEntries = recNum(rec, 'captureEntries', 2000);
  prefs.hostname = recStrArray(rec, 'hostname');
  prefs.skipServerCertVerify = recBool(rec, 'skipServerCertVerify', false);
  prefs.autoQuicBlock = recBool(rec, 'autoQuicBlock', true);
  prefs.h2 = recBool(rec, 'h2', false);
  prefs.decryptUntrusted = recBool(rec, 'decryptUntrusted', true);
  prefs.modules = [];
  for (const item of asObjectArray(rec['modules'])) {
    const m = asRecord(item);
    if (m === null) {
      continue;
    }
    const spec: MitmModuleSpec = new MitmModuleSpec();
    spec.name = recStr(m, 'name', '');
    spec.path = recStr(m, 'path', '');
    spec.enabled = recBool(m, 'enabled', true);
    if (spec.name !== '' && spec.path !== '') {
      prefs.modules.push(spec);
    }
  }
  return prefs;
}

export function cloneMitmPrefs(prefs: MitmPrefs): MitmPrefs {
  const out: MitmPrefs = new MitmPrefs();
  out.enable = prefs.enable;
  out.capture = prefs.capture;
  out.captureEntries = prefs.captureEntries;
  out.hostname = prefs.hostname.slice();
  out.skipServerCertVerify = prefs.skipServerCertVerify;
  out.autoQuicBlock = prefs.autoQuicBlock;
  out.h2 = prefs.h2;
  out.decryptUntrusted = prefs.decryptUntrusted;
  out.modules = [];
  for (const m of prefs.modules) {
    const spec: MitmModuleSpec = new MitmModuleSpec();
    spec.name = m.name;
    spec.path = m.path;
    spec.enabled = m.enabled;
    out.modules.push(spec);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Certificate
// ---------------------------------------------------------------------------

export class MitmCertificateInfo {
  pem: string = '';
  fingerprint: string = '';
  subject: string = '';
  notBefore: string = '';
  notAfter: string = '';
}

function parseMitmCertificateInfo(rec: Record<string, Object>): MitmCertificateInfo {
  const out: MitmCertificateInfo = new MitmCertificateInfo();
  out.pem = recStr(rec, 'pem', '');
  out.fingerprint = recStr(rec, 'fingerprint', '');
  out.subject = recStr(rec, 'subject', '');
  out.notBefore = recStr(rec, 'not-before', '');
  out.notAfter = recStr(rec, 'not-after', '');
  return out;
}

/** `mitm.certificate` / `mitm.generateCertificate` -> {certificate: info | null}. */
export function parseMitmCertificateEnvelope(value: Object | null): MitmCertificateInfo | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const cert = asRecord(rec['certificate']);
  if (cert === null) {
    return null;
  }
  return parseMitmCertificateInfo(cert);
}

/** `mitm.issueCertificate` -> {pem}. */
export function parseMitmPem(value: Object | null): string {
  const rec = asRecord(value);
  return rec !== null ? recStr(rec, 'pem', '') : '';
}

// ---------------------------------------------------------------------------
// Validate / issues (also the `issues` / `views` maps of a module view)
// ---------------------------------------------------------------------------

export class MitmIssue {
  index: number = 0;
  kind: string = '';
  message: string = '';
}

export class MitmListIssues {
  list: string = '';
  issues: MitmIssue[] = [];
}

export class MitmListCount {
  list: string = '';
  count: number = 0;
}

export class MitmValidateResult {
  issues: MitmListIssues[] = [];
  viewCounts: MitmListCount[] = [];

  totalIssues(): number {
    let n = 0;
    for (const group of this.issues) {
      n += group.issues.length;
    }
    return n;
  }

  totalViews(): number {
    let n = 0;
    for (const c of this.viewCounts) {
      n += c.count;
    }
    return n;
  }
}

function parseIssue(rec: Record<string, Object>): MitmIssue {
  const issue: MitmIssue = new MitmIssue();
  issue.index = recNum(rec, 'index', 0);
  issue.kind = recStr(rec, 'kind', '');
  issue.message = recStr(rec, 'message', '');
  return issue;
}

function parseIssueMap(value: Object | null): MitmListIssues[] {
  const rec = asRecord(value);
  const out: MitmListIssues[] = [];
  if (rec === null) {
    return out;
  }
  const keys = Object.keys(rec);
  for (const key of keys) {
    const group: MitmListIssues = new MitmListIssues();
    group.list = key;
    for (const item of asObjectArray(rec[key])) {
      const r = asRecord(item);
      if (r !== null) {
        group.issues.push(parseIssue(r));
      }
    }
    if (group.issues.length > 0) {
      out.push(group);
    }
  }
  return out;
}

function parseViewCounts(value: Object | null): MitmListCount[] {
  const rec = asRecord(value);
  const out: MitmListCount[] = [];
  if (rec === null) {
    return out;
  }
  const keys = Object.keys(rec);
  for (const key of keys) {
    const arr = asObjectArray(rec[key]);
    if (arr.length > 0) {
      const c: MitmListCount = new MitmListCount();
      c.list = key;
      c.count = arr.length;
      out.push(c);
    }
  }
  return out;
}

/**
 * `mitm.validate` -> {issues: {list: MitmIssue[]}, views: {list: MitmLineEntry[]}}.
 * `views` entries are only counted (the module editor shows counts).
 */
export function parseMitmValidateResult(value: Object | null): MitmValidateResult {
  const rec = asRecord(value);
  const out: MitmValidateResult = new MitmValidateResult();
  if (rec === null) {
    return out;
  }
  out.issues = parseIssueMap(rec['issues']);
  out.viewCounts = parseViewCounts(rec['views']);
  return out;
}

// ---------------------------------------------------------------------------
// Module view (mitm.readModule)
// ---------------------------------------------------------------------------

export class MitmModuleMeta {
  name: string = '';
  desc: string = '';
  author: string = '';
  icon: string = '';
  homepage: string = '';
  category: string = '';
  system: string = '';
  requirement: string = '';
  argumentsDesc: string = '';
}

export class MitmModuleArgument {
  name: string = '';
  /** 'text' | 'switch' | 'select' */
  kind: string = 'text';
  options: string[] = [];
  number: boolean = false;
  defaultValue: string = '';
  label: string = '';
  desc: string = '';
  line: number = 0;
}

export class MitmModuleResource {
  url: string = '';
  kind: string = '';
  lines: number = 0;
}

export class MitmModuleRule {
  line: number = 0;
  rule: string = '';
  policy: string = '';
  noResolve: boolean = false;
}

export class MitmModuleIgnored {
  line: number = 0;
  text: string = '';
  reason: string = '';
  detail: string = '';
}

export class MitmModuleView {
  format: string = '';
  meta: MitmModuleMeta = new MitmModuleMeta();
  /** Why the module takes no effect as a whole; '' when it does. */
  off: string = '';
  arguments: MitmModuleArgument[] = [];
  resources: MitmModuleResource[] = [];
  declaredScripts: number = 0;
  asksConsent: boolean = false;
  issues: MitmListIssues[] = [];
  viewCounts: MitmListCount[] = [];
  rules: MitmModuleRule[] = [];
  ruleSets: number = 0;
  ignored: MitmModuleIgnored[] = [];

  totalIssues(): number {
    let n = 0;
    for (const group of this.issues) {
      n += group.issues.length;
    }
    return n;
  }

  totalViews(): number {
    let n = 0;
    for (const c of this.viewCounts) {
      n += c.count;
    }
    return n;
  }
}

function parseModuleMeta(value: Object | null): MitmModuleMeta {
  const rec = asRecord(value);
  const out: MitmModuleMeta = new MitmModuleMeta();
  if (rec === null) {
    return out;
  }
  out.name = recStr(rec, 'name', '');
  out.desc = recStr(rec, 'desc', '');
  out.author = recStr(rec, 'author', '');
  out.icon = recStr(rec, 'icon', '');
  out.homepage = recStr(rec, 'homepage', '');
  out.category = recStr(rec, 'category', '');
  out.system = recStr(rec, 'system', '');
  out.requirement = recStr(rec, 'requirement', '');
  out.argumentsDesc = recStr(rec, 'argumentsDesc', '');
  return out;
}

function parseModuleArgument(rec: Record<string, Object>): MitmModuleArgument {
  const out: MitmModuleArgument = new MitmModuleArgument();
  out.name = recStr(rec, 'name', '');
  const kind = asRecord(rec['kind']);
  if (kind !== null) {
    out.kind = recStr(kind, 'type', 'text');
    out.options = recStrArray(kind, 'options');
  }
  out.number = recBool(rec, 'number', false);
  out.defaultValue = recStr(rec, 'default', '');
  out.label = recStr(rec, 'label', '');
  out.desc = recStr(rec, 'desc', '');
  out.line = recNum(rec, 'line', 0);
  return out;
}

function parseModuleRule(rec: Record<string, Object>): MitmModuleRule {
  const out: MitmModuleRule = new MitmModuleRule();
  out.line = recNum(rec, 'line', 0);
  out.rule = recStr(rec, 'rule', '');
  const policy = asRecord(rec['policy']);
  if (policy !== null) {
    out.policy = recStr(policy, 'builtin', '');
    if (out.policy === '') {
      out.policy = recStr(policy, 'named', '');
    }
  }
  out.noResolve = recBool(rec, 'noResolve', false);
  return out;
}

function parseModuleIgnored(rec: Record<string, Object>): MitmModuleIgnored {
  const out: MitmModuleIgnored = new MitmModuleIgnored();
  out.line = recNum(rec, 'line', 0);
  out.text = recStr(rec, 'text', '');
  out.reason = recStr(rec, 'reason', '');
  out.detail = recStr(rec, 'detail', '');
  return out;
}

function parseOffReason(value: Object | null): string {
  const rec = asRecord(value);
  if (rec === null) {
    return '';
  }
  return recStr(rec, 'reason', '');
}

export function parseMitmModuleView(value: Object | null): MitmModuleView {
  const rec = asRecord(value);
  const out: MitmModuleView = new MitmModuleView();
  if (rec === null) {
    return out;
  }
  out.format = recStr(rec, 'format', '');
  out.meta = parseModuleMeta(rec['meta']);
  out.off = parseOffReason(rec['off']);
  for (const item of asObjectArray(rec['arguments'])) {
    const r = asRecord(item);
    if (r !== null) {
      out.arguments.push(parseModuleArgument(r));
    }
  }
  for (const item of asObjectArray(rec['resources'])) {
    const r = asRecord(item);
    if (r !== null) {
      const res: MitmModuleResource = new MitmModuleResource();
      res.url = recStr(r, 'url', '');
      res.kind = recStr(r, 'kind', '');
      res.lines = asObjectArray(r['lines']).length;
      out.resources.push(res);
    }
  }
  out.declaredScripts = asObjectArray(rec['declaredScripts']).length;
  out.asksConsent = recBool(rec, 'asksConsent', false);
  out.issues = parseIssueMap(rec['issues']);
  out.viewCounts = parseViewCounts(rec['views']);
  for (const item of asObjectArray(rec['rules'])) {
    const r = asRecord(item);
    if (r !== null) {
      out.rules.push(parseModuleRule(r));
    }
  }
  out.ruleSets = asObjectArray(rec['ruleSets']).length;
  for (const item of asObjectArray(rec['ignored'])) {
    const r = asRecord(item);
    if (r !== null) {
      out.ignored.push(parseModuleIgnored(r));
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// Module status (mitm.moduleStatus)
// ---------------------------------------------------------------------------

export class MitmResourceStatus {
  url: string = '';
  kind: string = '';
  lines: number = 0;
  file: string = '';
  /** 'ok' | 'fetching' | 'failed' | 'missing' */
  state: string = '';
  error: string = '';
}

export class MitmRefusedRule {
  line: number = 0;
  detail: string = '';
}

export class MitmModuleStatus {
  name: string = '';
  enabled: boolean = false;
  inForce: boolean = false;
  /** 'unreadable' | 'duplicate' | '' */
  problem: string = '';
  problemDetail: string = '';
  /** 'requirement' | 'requirementUnreadable' | '' */
  off: string = '';
  resources: MitmResourceStatus[] = [];
  refusedRules: MitmRefusedRule[] = [];
}

export class MitmModuleStatusList {
  modules: MitmModuleStatus[] = [];
}

function parseProblemDetail(rec: Record<string, Object>): string {
  const problem = asRecord(rec['problem']);
  if (problem === null) {
    return '';
  }
  const reason = recStr(problem, 'reason', '');
  const detail = recStr(problem, 'detail', '');
  return detail !== '' ? reason + ': ' + detail : reason;
}

export function parseMitmModuleStatusList(value: Object | null): MitmModuleStatusList {
  const out: MitmModuleStatusList = new MitmModuleStatusList();
  const rec = asRecord(value);
  if (rec === null) {
    return out;
  }
  for (const item of asObjectArray(rec['modules'])) {
    const r = asRecord(item);
    if (r === null) {
      continue;
    }
    const st: MitmModuleStatus = new MitmModuleStatus();
    st.name = recStr(r, 'name', '');
    st.enabled = recBool(r, 'enabled', false);
    st.inForce = recBool(r, 'inForce', false);
    st.problem = parseProblemDetail(r);
    st.off = parseOffReason(r['off']);
    for (const resItem of asObjectArray(r['resources'])) {
      const rr = asRecord(resItem);
      if (rr === null) {
        continue;
      }
      const res: MitmResourceStatus = new MitmResourceStatus();
      res.url = recStr(rr, 'url', '');
      res.kind = recStr(rr, 'kind', '');
      res.lines = asObjectArray(rr['lines']).length;
      res.file = recStr(rr, 'file', '');
      res.state = recStr(rr, 'state', '');
      const err = asRecord(rr['error']);
      if (err !== null) {
        res.error = recStr(err, 'detail', '');
        const status = recOptNum(err, 'status');
        if (status !== undefined) {
          res.error = res.error + ' (' + status.toString() + ')';
        }
      }
      st.resources.push(res);
    }
    for (const refItem of asObjectArray(r['refusedRules'])) {
      const rr = asRecord(refItem);
      if (rr === null) {
        continue;
      }
      const refused: MitmRefusedRule = new MitmRefusedRule();
      refused.line = recNum(rr, 'line', 0);
      refused.detail = recStr(rr, 'detail', '');
      st.refusedRules.push(refused);
    }
    out.modules.push(st);
  }
  return out;
}

// ---------------------------------------------------------------------------
// Script output (mitm.runScript)
// ---------------------------------------------------------------------------

export class MitmScriptOutput {
  logs: string[] = [];
  result: string = '';
  error: string = '';

  hasOutput(): boolean {
    return this.logs.length > 0 || this.result !== '' || this.error !== '';
  }
}

/** `mitm.runScript` -> {result: {logs, result?, error?}} (tolerates an absent result). */
export function parseMitmScriptOutput(value: Object | null): MitmScriptOutput {
  const out: MitmScriptOutput = new MitmScriptOutput();
  const env = asRecord(value);
  if (env === null) {
    return out;
  }
  let rec = asRecord(env['result']);
  if (rec === null) {
    rec = env;
  }
  out.logs = recStrArray(rec, 'logs');
  out.result = recStr(rec, 'result', '');
  out.error = recStr(rec, 'error', '');
  return out;
}

// ---------------------------------------------------------------------------
// Exchanges (mitm.query / mitm.exchanges / mitm.exchange / mitm.body)
// ---------------------------------------------------------------------------

export class MitmApp {
  process: string = '';
  processPath: string = '';
  uid: number = -1;
}

export class MitmExchangeSummary {
  id: number = 0;
  start: string = '';
  pending: boolean = false;
  duration: number = 0;
  method: string = '';
  url: string = '';
  status: number = 0;
  requestSize: number = 0;
  responseSize: number = 0;
  error: string = '';
  host: string = '';
  path: string = '';
  contentType: string = '';
  statusClass: string = '';
  kind: string = '';
  rewritten: boolean = false;
  actionKinds: string[] = [];
  answer: string = '';
  connectionId: number = -1;
  app: MitmApp | null = null;
}

export class MitmAction {
  kind: string = '';
  phase: string = '';
  detail: string = '';
  module: string = '';
}

export class MitmRouteNote {
  rule: string = '';
  rulePayload: string = '';
  chains: string[] = [];
}

export class MitmExchangeDetail {
  summary: MitmExchangeSummary = new MitmExchangeSummary();
  connection: string = '';
  originalUrl: string = '';
  proto: string = '';
  reason: string = '';
  ttfb: number = 0;
  requestHeaders: MitmHeaderLine[] = [];
  responseHeaders: MitmHeaderLine[] = [];
  actions: MitmAction[] = [];
  route: MitmRouteNote | null = null;
}

export class MitmHeaderLine {
  name: string = '';
  values: string[] = [];
}

export class MitmExchangeList {
  capturing: boolean = false;
  since: string = '';
  closed: boolean = false;
  exchanges: MitmExchangeSummary[] = [];
}

export class MitmBody {
  data: string = '';
  truncated: boolean = false;
  encoding: string = '';
}

export class MitmQueryAnswer {
  capturing: boolean = false;
  since: string = '';
  version: number = 0;
  oldest: number = 0;
  held: number = 0;
  matched: number = 0;
  exchanges: MitmExchangeSummary[] = [];
  next: number = -1;
  unmatched: number[] = [];
  medianDuration: number = -1;
}

export class MitmFilter {
  text: string = '';
  methods: string[] = [];
  statuses: string[] = [];
  kinds: string[] = [];
  hosts: string[] = [];
  rewritten: boolean | null = null;
  slowMs: number | null = null;
  from: number | null = null;
  to: number | null = null;

  /** Only non-empty fields; `{filter: {...}}` of mitm.query. */
  toJson(): Record<string, Object> {
    const out: Record<string, Object> = {};
    if (this.text !== '') {
      out['text'] = this.text;
    }
    if (this.methods.length > 0) {
      out['methods'] = this.methods;
    }
    if (this.statuses.length > 0) {
      out['statuses'] = this.statuses;
    }
    if (this.kinds.length > 0) {
      out['kinds'] = this.kinds;
    }
    if (this.hosts.length > 0) {
      out['hosts'] = this.hosts;
    }
    if (this.rewritten !== null) {
      out['rewritten'] = this.rewritten;
    }
    if (this.slowMs !== null) {
      out['slowMs'] = this.slowMs;
    }
    if (this.from !== null) {
      out['from'] = this.from;
    }
    if (this.to !== null) {
      out['to'] = this.to;
    }
    return out;
  }
}

function parseApp(value: Object | null): MitmApp | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const app: MitmApp = new MitmApp();
  app.process = recStr(rec, 'process', '');
  app.processPath = recStr(rec, 'process-path', '');
  const uid = recOptNum(rec, 'uid');
  app.uid = uid !== undefined ? uid : -1;
  return app;
}

export function parseMitmExchangeSummary(rec: Record<string, Object>): MitmExchangeSummary {
  const out: MitmExchangeSummary = new MitmExchangeSummary();
  out.id = recNum(rec, 'id', 0);
  out.start = recStr(rec, 'start', '');
  out.pending = recBool(rec, 'pending', false);
  out.duration = recNum(rec, 'duration', 0);
  out.method = recStr(rec, 'method', '');
  out.url = recStr(rec, 'url', '');
  out.status = recNum(rec, 'status', 0);
  out.requestSize = recNum(rec, 'request-size', 0);
  out.responseSize = recNum(rec, 'response-size', 0);
  out.error = recStr(rec, 'error', '');
  out.host = recStr(rec, 'host', '');
  out.path = recStr(rec, 'path', '');
  out.contentType = recStr(rec, 'content-type', '');
  out.statusClass = recStr(rec, 'status-class', '');
  out.kind = recStr(rec, 'kind', 'other');
  out.rewritten = recBool(rec, 'rewritten', false);
  out.actionKinds = recStrArray(rec, 'action-kinds');
  out.answer = recStr(rec, 'answer', '');
  const conn = recOptNum(rec, 'connection-id');
  out.connectionId = conn !== undefined ? conn : -1;
  out.app = parseApp(rec['app']);
  return out;
}

function parseHeaderMap(value: Object | null): MitmHeaderLine[] {
  const rec = asRecord(value);
  const out: MitmHeaderLine[] = [];
  if (rec === null) {
    return out;
  }
  const keys = Object.keys(rec);
  for (const key of keys) {
    const line: MitmHeaderLine = new MitmHeaderLine();
    line.name = key;
    line.values = recStrArray(rec, key);
    out.push(line);
  }
  return out;
}

function parseActions(value: Object | null): MitmAction[] {
  const out: MitmAction[] = [];
  for (const item of asObjectArray(value)) {
    const rec = asRecord(item);
    if (rec === null) {
      continue;
    }
    const action: MitmAction = new MitmAction();
    action.kind = recStr(rec, 'kind', '');
    action.phase = recStr(rec, 'phase', '');
    action.detail = recStr(rec, 'detail', '');
    action.module = recStr(rec, 'module', '');
    out.push(action);
  }
  return out;
}

/** `mitm.exchanges` -> {result: {capturing, since?, exchanges, closed}}. */
export function parseMitmExchangesResult(value: Object | null): MitmExchangeList {
  const out: MitmExchangeList = new MitmExchangeList();
  const env = asRecord(value);
  if (env === null) {
    return out;
  }
  const rec = asRecord(env['result']);
  if (rec === null) {
    return out;
  }
  out.capturing = recBool(rec, 'capturing', false);
  out.since = recStr(rec, 'since', '');
  out.closed = recBool(rec, 'closed', false);
  for (const item of asObjectArray(rec['exchanges'])) {
    const r = asRecord(item);
    if (r !== null) {
      out.exchanges.push(parseMitmExchangeSummary(r));
    }
  }
  return out;
}

/** `mitm.exchange` -> {result: MitmExchange | null}. */
export function parseMitmExchangeResult(value: Object | null): MitmExchangeDetail | null {
  const env = asRecord(value);
  if (env === null) {
    return null;
  }
  const rec = asRecord(env['result']);
  if (rec === null) {
    return null;
  }
  const out: MitmExchangeDetail = new MitmExchangeDetail();
  out.summary = parseMitmExchangeSummary(rec);
  out.connection = recStr(rec, 'connection', '');
  out.originalUrl = recStr(rec, 'original-url', '');
  out.proto = recStr(rec, 'proto', '');
  out.reason = recStr(rec, 'reason', '');
  out.ttfb = recNum(rec, 'ttfb', 0);
  out.requestHeaders = parseHeaderMap(rec['request-header']);
  out.responseHeaders = parseHeaderMap(rec['response-header']);
  out.actions = parseActions(rec['actions']);
  const route = asRecord(rec['route']);
  if (route !== null) {
    const note: MitmRouteNote = new MitmRouteNote();
    note.rule = recStr(route, 'rule', '');
    note.rulePayload = recStr(route, 'rule-payload', '');
    note.chains = recStrArray(route, 'chains');
    out.route = note;
  }
  return out;
}

/** `mitm.query` -> MitmQueryAnswer. */
export function parseMitmQueryAnswer(value: Object | null): MitmQueryAnswer {
  const out: MitmQueryAnswer = new MitmQueryAnswer();
  const rec = asRecord(value);
  if (rec === null) {
    return out;
  }
  out.capturing = recBool(rec, 'capturing', false);
  out.since = recStr(rec, 'since', '');
  out.version = recNum(rec, 'version', 0);
  out.oldest = recNum(rec, 'oldest', 0);
  out.held = recNum(rec, 'held', 0);
  out.matched = recNum(rec, 'matched', 0);
  for (const item of asObjectArray(rec['exchanges'])) {
    const r = asRecord(item);
    if (r !== null) {
      out.exchanges.push(parseMitmExchangeSummary(r));
    }
  }
  const next = recOptNum(rec, 'next');
  out.next = next !== undefined ? next : -1;
  for (const item of asObjectArray(rec['unmatched'])) {
    const n = Number(item);
    if (isFinite(n)) {
      out.unmatched.push(n);
    }
  }
  const median = recOptNum(rec, 'median-duration');
  out.medianDuration = median !== undefined ? median : -1;
  return out;
}

/** `mitm.body` -> {result: {data(base64), truncated?, encoding?} | null}. */
export function parseMitmBodyResult(value: Object | null): MitmBody | null {
  const env = asRecord(value);
  if (env === null) {
    return null;
  }
  const rec = asRecord(env['result']);
  if (rec === null) {
    return null;
  }
  const out: MitmBody = new MitmBody();
  out.data = recStr(rec, 'data', '');
  out.truncated = recBool(rec, 'truncated', false);
  out.encoding = recStr(rec, 'encoding', '');
  return out;
}

/** Small status label helper used by the exchange rows. */
export function mitmExchangeStatusLabel(ex: MitmExchangeSummary): string {
  if (ex.pending) {
    return 'pending';
  }
  if (ex.status > 0) {
    return ex.status.toString();
  }
  if (ex.statusClass !== '') {
    return ex.statusClass;
  }
  return ex.error !== '' ? 'error' : '—';
}

/** `recOptStr` is re-exported for pages that read raw RpcError data. */
export function mitmOptStr(rec: Record<string, Object>, key: string): string {
  const v = recOptStr(rec, key);
  return v !== undefined ? v : '';
}
