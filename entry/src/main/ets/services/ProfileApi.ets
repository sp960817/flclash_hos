/**
 * Profile / subscription API (WS3).
 *
 *  - HTTP subscription download with `subscription-userinfo` + `content-disposition` parsing
 *  - file picker (DocumentViewPicker), QR scan (ScanKit), clipboard
 *  - concord RPCs: config.apply source.compose (Recipe), profile.preview, profile.inspect,
 *    config.validate, convert.subscription / encodeLinks / decodeLinks, ruleSet.dump /
 *    inspect / compile, geo.update, provider.sideLoad / list / update
 *
 * Everything goes through `ConcordCore.get().request(...)` (ARCHITECTURE §6.1) or the
 * typed helpers WS0 exposed on ConcordCore; no WS0-owned file is edited.
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { http } from '@kit.NetworkKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { ConcordCore, Params } from './ConcordCore';
import { RpcParams } from './JsonRpc';
import { RpcError, asObjectArray, asRecord, recNum, recStr, recStrArray } from './models/CoreModels';
import { ProfileItem } from './Models';
import {
  ConfigIssue,
  OutboundRef,
  ProfileInspect,
  ProfilePreview,
  ProviderInfo,
  RuleSetInfo,
  SubscriptionInfo,
  parseProviderList,
  parseValidateIssues
} from './models/ProfileModels';
import { PatchEntry, Recipe, RecipeHooks, addedRulesPatch, sourceRecipeOf } from './Recipe';

// ---- errors -----------------------------------------------------------------

export function errorText(err: Object | null | undefined): string {
  if (err instanceof Error) {
    return err.message;
  }
  return 'unknown error';
}

export function errorKind(err: Object | null | undefined): string {
  if (err instanceof RpcError) {
    return err.kind;
  }
  return '';
}

// ---- HTTP subscription fetch -----------------------------------------------

export class FetchResult {
  ok: boolean = false;
  content: string = '';
  userinfo: SubscriptionInfo | null = null;
  /** File name suggested by `content-disposition` ('' when absent). */
  filename: string = '';
  status: number = 0;
  error: string = '';
}

function headerValue(header: Object | null | undefined, name: string): string {
  const rec = asRecord(header);
  if (rec === null) {
    return '';
  }
  const wanted: string = name.toLowerCase();
  const keys: string[] = Object.keys(rec);
  for (const key of keys) {
    if (key.toLowerCase() === wanted) {
      const value: Object = rec[key];
      if (typeof value === 'string') {
        return value;
      }
      if (Array.isArray(value)) {
        const parts: string[] = [];
        for (const item of value as Object[]) {
          parts.push(String(item));
        }
        return parts.join(', ');
      }
      return String(value);
    }
  }
  return '';
}

/** FlClash `getFileNameForDisposition`: `attachment; filename="x.yaml"` / `filename*=UTF-8''x`. */
export function fileNameFromDisposition(disposition: string): string {
  if (disposition === '') {
    return '';
  }
  const star: number = disposition.toLowerCase().indexOf("filename*=");
  if (star >= 0) {
    let raw: string = disposition.substring(star + 10).trim();
    const semi: number = raw.indexOf(';');
    if (semi >= 0) {
      raw = raw.substring(0, semi);
    }
    const quote: number = raw.indexOf("''");
    if (quote >= 0) {
      raw = raw.substring(quote + 2);
    }
    try {
      return decodeURIComponent(raw).trim();
    } catch (err) {
      return raw.trim();
    }
  }
  const plain: number = disposition.toLowerCase().indexOf('filename=');
  if (plain < 0) {
    return '';
  }
  let name: string = disposition.substring(plain + 9).trim();
  const semi: number = name.indexOf(';');
  if (semi >= 0) {
    name = name.substring(0, semi);
  }
  if (name.startsWith('"') && name.endsWith('"') && name.length >= 2) {
    name = name.substring(1, name.length - 1);
  }
  return name.trim();
}

/** Downloads a subscription/config body and reads `subscription-userinfo`. */
export async function fetchSubscription(url: string, userAgent: string = ''): Promise<FetchResult> {
  const out: FetchResult = new FetchResult();
  const request = http.createHttp();
  try {
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 15000,
      readTimeout: 30000
    };
    if (userAgent !== '') {
      options.header = { 'User-Agent': userAgent };
    }
    const response = await request.request(url, options);
    out.status = response.responseCode;
    if (response.responseCode !== 200) {
      out.error = 'HTTP ' + response.responseCode.toString();
      return out;
    }
    out.content = typeof response.result === 'string' ? response.result as string : JSON.stringify(response.result);
    const body: string = out.content.trim();
    if (body === '' || body.startsWith('<') || body.indexOf('\u0000') >= 0 ||
      headerValue(response.header, 'content-type').toLowerCase().startsWith('text/html')) {
      out.error = 'Empty or invalid download';
      return out;
    }
    const infoHeader: string = headerValue(response.header, 'subscription-userinfo');
    if (infoHeader !== '') {
      out.userinfo = SubscriptionInfo.parse(infoHeader);
    }
    out.filename = fileNameFromDisposition(headerValue(response.header, 'content-disposition'));
    out.ok = true;
    return out;
  } catch (err) {
    out.error = errorText(err);
    return out;
  } finally {
    request.destroy();
  }
}

/** Writes a profile file (create/truncate). */
export function writeProfileFile(path: string, content: string): boolean {
  try {
    const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
    try {
      const bytes = new util.TextEncoder().encodeInto(content);
      return fs.writeSync(file.fd, bytes.buffer) === bytes.byteLength;
    } finally {
      fs.closeSync(file);
    }
  } catch (err) {
    return false;
  }
}

export function readTextFile(path: string): string {
  try {
    if (!fs.accessSync(path)) {
      return '';
    }
    return fs.readTextSync(path);
  } catch (err) {
    return '';
  }
}

/** Clash YAML for decoded share-link proxies (JSON flow objects are valid YAML). */
export function proxiesToYaml(proxies: Object[]): string {
  if (proxies.length === 0) {
    return '';
  }
  let out: string = 'proxies:\n';
  for (const proxy of proxies) {
    out += '  - ' + JSON.stringify(proxy) + '\n';
  }
  return out;
}

// ---- device inputs: file picker / QR scan / clipboard ----------------------

export class PickedFile {
  name: string = '';
  content: string = '';
}

/** DocumentViewPicker profile file import (FlClash `addProfileFormFile`). */
export async function pickProfileFile(context: common.Context): Promise<PickedFile | null> {
  return await pickAnyTextFile(context, ['Clash profiles|.yaml,.yml,.txt,.conf,.json']);
}

/** DocumentViewPicker with custom suffix filters → file name + UTF-8 text. */
export async function pickAnyTextFile(context: common.Context, filters: string[]): Promise<PickedFile | null> {
  try {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = filters;
    const documentPicker = new picker.DocumentViewPicker(context);
    const uris: string[] = await documentPicker.select(options);
    if (uris.length === 0) {
      return null;
    }
    const uri: string = uris[0];
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    let content: string = '';
    try {
      const size: number = fs.statSync(file.fd).size;
      const buffer: ArrayBuffer = new ArrayBuffer(size);
      const read: number = fs.readSync(file.fd, buffer);
      const bytes: Uint8Array = new Uint8Array(buffer, 0, read);
      content = util.TextDecoder.create('utf-8').decodeToString(bytes);
    } finally {
      fs.closeSync(file);
    }
    const picked: PickedFile = new PickedFile();
    picked.name = fileNameOf(uri);
    picked.content = content;
    return picked;
  } catch (err) {
    return null;
  }
}

export function fileNameOf(path: string): string {
  const slash: number = path.lastIndexOf('/');
  const rawName: string = slash >= 0 ? path.substring(slash + 1) : path;
  try {
    return decodeURIComponent(rawName);
  } catch (err) {
    return rawName;
  }
}

export function ensureDir(path: string): boolean {
  try {
    if (!fs.accessSync(path)) {
      fs.mkdirSync(path);
    }
    return true;
  } catch (err) {
    return false;
  }
}

/** Saves imported script/providers text under `<filesDir>/scripts/` → returns the path ('' on failure). */
export function saveAuxFile(filesDir: string, kind: string, name: string, content: string): string {
  if (filesDir === '') {
    return '';
  }
  const dir: string = filesDir + '/' + kind;
  if (!ensureDir(dir)) {
    return '';
  }
  const safe: string = name.replace(new RegExp('[^A-Za-z0-9._-]', 'g'), '_');
  const path: string = dir + '/' + Date.now().toString() + '_' + (safe !== '' ? safe : 'file.txt');
  if (!writeProfileFile(path, content)) {
    return '';
  }
  return path;
}

/** ScanKit QR scan → raw text ('' on cancel/failure). Needs ohos.permission.CAMERA. */
export async function scanQrCode(context: common.Context): Promise<string> {
  try {
    const options: scanBarcode.ScanOptions = {
      scanTypes: [scanCore.ScanType.QR_CODE],
      enableMultiMode: false,
      enableAlbum: true
    };
    const result = await scanBarcode.startScanForResult(context, options);
    return result.originalValue !== undefined ? result.originalValue : '';
  } catch (err) {
    return '';
  }
}

/**
 * Current clipboard text ('' when empty). Needs clipboard read access: call it
 * directly from a PasteButton onClick handler (one-time authorization grant);
 * without READ_PASTEBOARD it returns '' outside that grant.
 */
export async function readClipboardText(): Promise<string> {
  try {
    const data = pasteboard.getSystemPasteboard().getDataSync();
    if (data === null || data === undefined) {
      return '';
    }
    return data.getPrimaryText();
  } catch (err) {
    return '';
  }
}

/** Writes text to the system clipboard. */
export async function copyToClipboard(text: string): Promise<boolean> {
  try {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    await pasteboard.getSystemPasteboard().setData(data);
    return true;
  } catch (err) {
    return false;
  }
}

// ---- concord RPCs -----------------------------------------------------------

/** `profile.preview {compose: Recipe, sections?, document?}` → ProfilePreview. */
export async function previewProfile(recipe: Recipe, document: boolean = false): Promise<ProfilePreview | null> {
  const params = new Params().set('compose', recipe.toJson());
  if (document) {
    params.set('document', true);
  }
  const result = await ConcordCore.get().request('profile.preview', params.build(), 30000);
  return ProfilePreview.parse(result);
}

/** `profile.inspect {profile:{path}}` → ProfileInspect. */
export async function inspectProfile(path: string): Promise<ProfileInspect | null> {
  const ref: RpcParams = new Params().set('path', path).build();
  const result = await ConcordCore.get().request('profile.inspect', new Params().set('profile', ref).build());
  return ProfileInspect.parse(result);
}

/** `config.validate {profile:{path}}` → issues. */
export async function validateProfile(path: string): Promise<ConfigIssue[]> {
  const ref: RpcParams = new Params().set('path', path).build();
  const result = await ConcordCore.get().request('config.validate', new Params().set('profile', ref).build(), 30000);
  return parseValidateIssues(result);
}

// ---- age-encrypted profiles (Gap 11 — FlClash controller.validateProfile) ---

/** FlClash `File.isAgeEncrypted`: armored age header at the start of the file. */
export function isAgeArmored(text: string): boolean {
  return text.startsWith('-----BEGIN AGE ENCRYPTED FILE-----');
}

/**
 * `config.decrypt {profile:{path}, key, output:{inline:true}}` → plaintext.
 * Throws when the core rejects the key or the file is not a valid age message.
 */
export async function decryptProfileText(path: string, key: string): Promise<string> {
  const result: Object | null = await ConcordCore.get().decryptConfig(path, key);
  const rec = asRecord(result);
  if (rec === null) {
    return '';
  }
  const text = rec['text'];
  return typeof text === 'string' ? text as string : '';
}

/** Saves `text` through DocumentViewPicker.save (returns true when written). */
export async function saveTextFile(context: common.Context, fileName: string, text: string): Promise<boolean> {
  try {
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [fileName];
    const documentPicker = new picker.DocumentViewPicker(context);
    const uris: string[] = await documentPicker.save(options);
    if (uris.length === 0) {
      return false;
    }
    const file = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, text);
    } finally {
      fs.closeSync(file);
    }
    return true;
  } catch (err) {
    return false;
  }
}

/** `convert.subscription {profile:{path}}` → proxies (flattened raw JSON objects). */
export async function convertSubscription(path: string): Promise<Object[]> {
  const ref: RpcParams = new Params().set('path', path).build();
  const result = await ConcordCore.get().request('convert.subscription', new Params().set('profile', ref).build(), 30000);
  const rec = asRecord(result);
  if (rec === null) {
    return [];
  }
  return asObjectArray(rec['proxies']);
}

/** Validate the isolated source before hooks and overrides, like CoreController.validateProfile. */
export async function prepareSubscription(path: string, content: string, key: string): Promise<string> {
  let text: string = isAgeArmored(content.trimStart()) ? content.trimStart() : content;
  if (!writeProfileFile(path, text)) {
    throw new Error('write failed');
  }
  if (isAgeArmored(text)) {
    if (key === '') {
      throw new Error('Missing age key');
    }
    text = await decryptProfileText(path, key);
    if (text.trim() === '' || !writeProfileFile(path, text)) {
      throw new Error('decrypt failed');
    }
  }
  const recipe: Recipe = Recipe.ofSource(path);
  let preview: ProfilePreview | null;
  try {
    preview = await previewProfile(recipe, true);
  } catch (err) {
    const failure: Error = err instanceof Error ? err : new Error(errorText(err));
    if (errorKind(err) !== 'rejected') {
      throw failure;
    }
    const converted: string = proxiesToYaml(await convertSubscription(path));
    if (converted === '') {
      throw failure;
    }
    if (!writeProfileFile(path, converted)) {
      throw new Error('write failed');
    }
    text = converted;
    preview = await previewProfile(recipe, true);
  }
  // Unknown YAML keys (including JSON error envelopes) can parse as an empty config.
  if (preview === null || (preview.proxies.length === 0 && preview.proxyGroups.length === 0 &&
    preview.rules === 0 && !new RegExp('(?:^|[,{\\n])\\s*["\']?proxy-providers["\']?\\s*:').test(text))) {
    throw new Error('No proxies, providers, groups or rules in subscription');
  }
  return text;
}

/** `convert.encodeLinks {proxies}` → share links. */
export async function encodeLinks(proxies: Object[]): Promise<string[]> {
  const result = await ConcordCore.get().request('convert.encodeLinks', new Params().set('proxies', proxies).build(), 30000);
  const rec = asRecord(result);
  if (rec === null) {
    return [];
  }
  return recStrArray(rec, 'links');
}

/** `convert.decodeLinks {lines}` (param is `lines`, not `links`) → one proxy list per line. */
export async function decodeLinks(lines: string[]): Promise<Object[][]> {
  const result = await ConcordCore.get().request('convert.decodeLinks', new Params().set('lines', lines).build(), 30000);
  const rec = asRecord(result);
  if (rec === null) {
    return [];
  }
  const out: Object[][] = [];
  const results: Object[] = asObjectArray(rec['results']);
  for (const item of results) {
    out.push(Array.isArray(item) ? item as Object[] : []);
  }
  return out;
}

/** `ruleSet.dump {profile:{path}, output:{inline:true}}` → text. */
export async function ruleSetDump(path: string): Promise<string> {
  const ref: RpcParams = new Params().set('path', path).build();
  const output: RpcParams = new Params().set('inline', true).build();
  const result = await ConcordCore.get().request('ruleSet.dump',
    new Params().set('profile', ref).set('output', output).build(), 60000);
  const rec = asRecord(result);
  if (rec === null) {
    return '';
  }
  return recStr(rec, 'text', '');
}

/** `ruleSet.inspect {name, url?}` → {behavior, format}. */
export async function ruleSetInspect(name: string, url: string = ''): Promise<RuleSetInfo | null> {
  const params = new Params().set('name', name);
  if (url !== '') {
    params.set('url', url);
  }
  const result = await ConcordCore.get().request('ruleSet.inspect', params.build(), 30000);
  return RuleSetInfo.parse(result);
}

/** `ruleSet.compile {name, url?}` → {behavior, format}. */
export async function ruleSetCompile(name: string, url: string = ''): Promise<RuleSetInfo | null> {
  const params = new Params().set('name', name);
  if (url !== '') {
    params.set('url', url);
  }
  const result = await ConcordCore.get().request('ruleSet.compile', params.build(), 60000);
  return RuleSetInfo.parse(result);
}

/** `geo.update {type}` — types the core accepts: MMDB, ASN, GEOSITE. */
export async function geoUpdate(kind: string): Promise<void> {
  await ConcordCore.get().request('geo.update', new Params().set('type', kind).build(), 120000);
}

/** `provider.list` → providers. */
export async function providerList(): Promise<ProviderInfo[]> {
  const result = await ConcordCore.get().request('provider.list');
  return parseProviderList(result);
}

/** `provider.update {name}`. */
export async function providerUpdate(name: string): Promise<void> {
  await ConcordCore.get().request('provider.update', new Params().set('name', name).build(), 120000);
}

/** `provider.sideLoad {name, data}` — replace a provider's content with pasted text. */
export async function providerSideLoad(name: string, data: string): Promise<void> {
  await ConcordCore.get().request('provider.sideLoad', new Params().set('name', name).set('data', data).build(), 60000);
}

// ---- Recipe apply (P15 / F11) ----------------------------------------------

/** What a profile's Recipe needs beyond the profile file itself. */
export class RecipeOptions {
  trustInbounds: boolean = false;
  scriptPath: string = '';
  providersPath: string = '';
  /** Host patch entries (WS2 overrides/config); override-provider entries are merged first. */
  patch: PatchEntry[] = [];
  /** Raw added-rule lines of the profile (ProfileMeta.addedRules) → `prepend /rules`. */
  addedRules: string[] = [];
  hostEffects: boolean = true;
}

export class ApplyResult {
  ok: boolean = false;
  error: string = '';
  /** RpcError kind ('' when not an RPC error); 'unsupported' → caller may fall back to whole apply. */
  kind: string = '';
  warnings: number = 0;
}

/**
 * Recipe for `profile` = sourceRecipeOf(...) with the override provider's patch (if any),
 * `options.patch`, and the profile's added rules (`prepend /rules`); `host-effects` false
 * when `hostEffects` is false.
 */
export function buildRecipeForProfile(profile: ProfileItem, options: RecipeOptions): Recipe {
  const recipe: Recipe = sourceRecipeOf(profile.path, profile.type, options.trustInbounds,
    options.scriptPath, options.providersPath);
  const merged: PatchEntry[] = [];
  for (const entry of RecipeHooks.overridePatchOf(profile.id)) {
    merged.push(entry);
  }
  for (const entry of options.patch) {
    merged.push(entry);
  }
  // FlClash `_ruleEntries`: added rules go after the script, ahead of profile rules.
  const addedPatch: PatchEntry | null = addedRulesPatch(options.addedRules);
  if (addedPatch !== null) {
    merged.push(addedPatch);
  }
  return recipe.withPatch(merged, options.hostEffects);
}

// ProfilesState commits the new selection only after the core accepts it.
let profileApplies: number = 0;

export function profileApplyPending(): boolean {
  return profileApplies > 0;
}

/**
 * Applies a profile through `config.apply { source: { compose: { compose: Recipe, selection,
 * options, tailscaleInbound } } }` (FlClash v0.9.7 always applies via Recipe).
 */
export async function applyProfileWithRecipe(profile: ProfileItem, options: RecipeOptions,
  selection: Record<string, Object>): Promise<ApplyResult> {
  const out: ApplyResult = new ApplyResult();
  const recipe: Recipe = buildRecipeForProfile(profile, options);
  profileApplies++;
  try {
    const result = await ConcordCore.get().applyCompose(RecipeHooks.forProfile(recipe.toJson(), profile.id), selection);
    const rec = asRecord(result);
    if (rec !== null) {
      const warnings = asObjectArray(rec['warnings']);
      out.warnings = warnings.length;
    }
    out.ok = true;
    return out;
  } catch (err) {
    out.error = errorText(err);
    out.kind = errorKind(err);
    return out;
  } finally {
    profileApplies--;
  }
}

/** Parsed `config.apply` warnings count helper (kept for preview/apply reporting). */
export function warningCount(result: Object | null): number {
  const rec = asRecord(result);
  if (rec === null) {
    return 0;
  }
  return asObjectArray(rec['warnings']).length;
}

/** Counts used by the preview page summary. */
export function previewCounts(preview: ProfilePreview | null): string {
  if (preview === null) {
    return '';
  }
  return preview.proxies.length.toString() + ' proxies · ' + preview.proxyGroups.length.toString()
    + ' groups · ' + preview.rules.toString() + ' rules';
}

export function refNames(refs: OutboundRef[], limit: number): string[] {
  const out: string[] = [];
  let i: number = 0;
  while (i < refs.length && i < limit) {
    out.push(refs[i].name + (refs[i].type !== '' ? ' (' + refs[i].type + ')' : ''));
    i++;
  }
  return out;
}

export function numericField(rec: Record<string, Object>, key: string): number {
  return recNum(rec, key, 0);
}
