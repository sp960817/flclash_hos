/**
 * Proxy-group icon resolution (T4 — FlClash v0.9.7 `lib/widgets/icon.dart`
 * CommonTargetIcon / GroupMonogram + `lib/models/common.dart` matchIconNames).
 *
 * A group's `icon` string (concord `GroupInfo.icon`, parsed in CoreModels) can
 * be:
 *   - an http(s) URL (what FlClash's icon picker stores: icon-set entry URL);
 *   - a data:image/...;base64 URI (FlClash CommonTargetIcon decodes base64 too);
 *   - a bundled media name (`bolt`, `dns`, `ic_tools_dns`, `tab_proxies` …)
 *     resolved against the app's `ic_*` media resources (case/punctuation
 *     insensitive, like FlClash's compact alphanumeric name matching);
 *   - an emoji / short symbol glyph shown as-is;
 *   - an icon-set reference: `name:<icon>`, `set:<icon>`, `set:<set>/<icon>`
 *     or `@<set>/<icon>`. Icons from the device-local icon sets are matched
 *     with FlClash's compact-name scoring (exact 3, contains 2/1, shorter
 *     wins ties); a set whose own `url` carries a `{name}` template builds
 *     the URL from that template.
 *   - anything else resolves to `none`, and the caller shows the group
 *     monogram (first letter/digit past leading emoji, like GroupMonogram).
 */
import { IconSet, IconSetIcon } from './models/ProfileModels';

export class ResolvedIcon {
  /** 'none' | 'media' | 'url' | 'text' */
  kind: string = 'none';
  url: string = '';
  text: string = '';
  mediaKey: string = '';
}

// ---- bundled media ---------------------------------------------------------

function isAsciiAlnum(code: number): boolean {
  return (code >= 48 && code <= 57) || (code >= 97 && code <= 122);
}

/** FlClash `_compactIconName`: lowercase, drop everything but [a-z0-9]. */
export function compactIconName(value: string): string {
  const lower: string = value.toLowerCase();
  let out: string = '';
  for (let i = 0; i < lower.length; i++) {
    const c: number = lower.charCodeAt(i);
    if (isAsciiAlnum(c)) {
      out += lower.charAt(i);
    }
  }
  return out;
}

/** `token/dns` → `token_dns`, `ic_dns` → `ic_dns` (single underscores). */
function normalizeMediaKey(raw: string): string {
  const lower: string = raw.trim().toLowerCase();
  let out: string = '';
  let lastUnderscore: boolean = false;
  for (let i = 0; i < lower.length; i++) {
    const c: number = lower.charCodeAt(i);
    if (isAsciiAlnum(c)) {
      out += lower.charAt(i);
      lastUnderscore = false;
    } else if (!lastUnderscore && out.length > 0) {
      out += '_';
      lastUnderscore = true;
    }
  }
  if (out.endsWith('_')) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

/** Bundled `ic_*` media resource for an exact media key, else null. */
export function bundledMedia(key: string): Resource | null {
  switch (key) {
    case 'ic_add':
      return $r('app.media.ic_add');
    case 'ic_arrow_back':
      return $r('app.media.ic_arrow_back');
    case 'ic_check':
      return $r('app.media.ic_check');
    case 'ic_chevron_right':
      return $r('app.media.ic_chevron_right');
    case 'ic_close':
      return $r('app.media.ic_close');
    case 'ic_delete':
      return $r('app.media.ic_delete');
    case 'ic_edit':
      return $r('app.media.ic_edit');
    case 'ic_language':
      return $r('app.media.ic_language');
    case 'ic_logs':
      return $r('app.media.ic_logs');
    case 'ic_more':
      return $r('app.media.ic_more');
    case 'ic_requests':
      return $r('app.media.ic_requests');
    case 'ic_reset':
      return $r('app.media.ic_reset');
    case 'ic_resources':
      return $r('app.media.ic_resources');
    case 'ic_search':
      return $r('app.media.ic_search');
    case 'ic_settings':
      return $r('app.media.ic_settings');
    case 'ic_tab_dashboard':
      return $r('app.media.ic_tab_dashboard');
    case 'ic_tab_profiles':
      return $r('app.media.ic_tab_profiles');
    case 'ic_tab_proxies':
      return $r('app.media.ic_tab_proxies');
    case 'ic_tab_tools':
      return $r('app.media.ic_tab_tools');
    case 'ic_theme':
      return $r('app.media.ic_theme');
    case 'ic_tools_about':
      return $r('app.media.ic_tools_about');
    case 'ic_tools_access':
      return $r('app.media.ic_tools_access');
    case 'ic_tools_backup':
      return $r('app.media.ic_tools_backup');
    case 'ic_tools_developer':
      return $r('app.media.ic_tools_developer');
    case 'ic_tools_disclaimer':
      return $r('app.media.ic_tools_disclaimer');
    case 'ic_tools_dns':
      return $r('app.media.ic_tools_dns');
    case 'ic_tools_hosts':
      return $r('app.media.ic_tools_hosts');
    case 'ic_tools_mitm':
      return $r('app.media.ic_tools_mitm');
    case 'ic_tools_ntp':
      return $r('app.media.ic_tools_ntp');
    case 'ic_tools_sniffer':
      return $r('app.media.ic_tools_sniffer');
    case 'ic_tools_tailscale':
      return $r('app.media.ic_tools_tailscale');
    case 'ic_tools_tun':
      return $r('app.media.ic_tools_tun');
    case 'ic_tools_update':
      return $r('app.media.ic_tools_update');
    case 'ic_tools_user_agent':
      return $r('app.media.ic_tools_user_agent');
    case 'ic_usage':
      return $r('app.media.ic_usage');
    default:
      return null;
  }
}

/** Non-null wrapper for rendering a resolved media key. */
export function mediaResource(key: string): Resource {
  const res: Resource | null = bundledMedia(key);
  if (res !== null) {
    return res;
  }
  return $r('app.media.ic_tab_proxies');
}

/**
 * Maps a loose name (`dns`, `tools_dns`, `tab_proxies`, `ic_add` …) to a
 * bundled media key, or '' when nothing matches.
 */
export function bundledKeyForName(raw: string): string {
  const key: string = normalizeMediaKey(raw);
  if (key === '') {
    return '';
  }
  const candidates: string[] = [];
  if (key.startsWith('ic_')) {
    candidates.push(key);
  } else {
    candidates.push('ic_' + key);
    candidates.push('ic_tools_' + key);
    candidates.push('ic_tab_' + key);
  }
  if (key.startsWith('tools_')) {
    candidates.push('ic_' + key);
  }
  if (key.startsWith('tab_')) {
    candidates.push('ic_' + key);
  }
  for (let i = 0; i < candidates.length; i++) {
    if (bundledMedia(candidates[i]) !== null) {
      return candidates[i];
    }
  }
  return '';
}

// ---- emoji / monogram ------------------------------------------------------

function isVariationOrJoiner(cp: number): boolean {
  return cp === 0xFE0F || cp === 0xFE0E || cp === 0x200D || cp === 0x20E3;
}

/** True when `raw` is a short emoji/symbol glyph (no letters, no ASCII words). */
export function isEmojiOnly(raw: string): boolean {
  const s: string = raw.trim();
  if (s.length === 0 || s.length > 16) {
    return false;
  }
  let sawEmoji: boolean = false;
  let i: number = 0;
  while (i < s.length) {
    const c: number = s.charCodeAt(i);
    let cp: number = c;
    let step: number = 1;
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      const c2: number = s.charCodeAt(i + 1);
      if (c2 >= 0xDC00 && c2 <= 0xDFFF) {
        cp = (c - 0xD800) * 0x400 + (c2 - 0xDC00) + 0x10000;
        step = 2;
      }
    }
    i += step;
    if (isVariationOrJoiner(cp)) {
      continue;
    }
    if (cp >= 0x1F000 && cp <= 0x1FAFF) {
      sawEmoji = true;
      continue;
    }
    if (cp >= 0x2190 && cp <= 0x2BFF) {
      // arrows, misc symbols, dingbats, geometric shapes, stars
      sawEmoji = true;
      continue;
    }
    if (cp === 0x00A9 || cp === 0x00AE || cp === 0x2122 || cp === 0x203C || cp === 0x2049) {
      sawEmoji = true;
      continue;
    }
    // any ASCII letter/digit/punctuation or other letter means plain text
    return false;
  }
  return sawEmoji;
}

function isNameLetterOrDigit(cp: number): boolean {
  if ((cp >= 48 && cp <= 57) || (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122)) {
    return true;
  }
  if (cp >= 0x00C0 && cp <= 0x024F) {
    return true; // Latin extended
  }
  if (cp >= 0x0370 && cp <= 0x03FF) {
    return true; // Greek
  }
  if (cp >= 0x0400 && cp <= 0x04FF) {
    return true; // Cyrillic
  }
  if (cp >= 0x3040 && cp <= 0x30FF) {
    return true; // Kana
  }
  if (cp >= 0x3400 && cp <= 0x9FFF) {
    return true; // CJK
  }
  if (cp >= 0xAC00 && cp <= 0xD7AF) {
    return true; // Hangul
  }
  return false;
}

/**
 * FlClash `GroupMonogram`: first letter or digit of the name (past any leading
 * emoji), uppercased; when there is none, the first character.
 */
export function groupMonogram(name: string): string {
  const s: string = name.trim();
  if (s === '') {
    return '';
  }
  let i: number = 0;
  while (i < s.length) {
    const c: number = s.charCodeAt(i);
    if (c >= 0xDC00 && c <= 0xDFFF) {
      i++;
      continue;
    }
    let cp: number = c;
    let step: number = 1;
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
      const c2: number = s.charCodeAt(i + 1);
      if (c2 >= 0xDC00 && c2 <= 0xDFFF) {
        cp = (c - 0xD800) * 0x400 + (c2 - 0xDC00) + 0x10000;
        step = 2;
      }
    }
    if (isNameLetterOrDigit(cp)) {
      const raw: string = step === 2 ? s.substring(i, i + 2) : s.substring(i, i + 1);
      return raw.toUpperCase();
    }
    i += step;
  }
  return s.substring(0, 1);
}

// ---- icon sets -------------------------------------------------------------

function iconFileStem(name: string): string {
  const dot: number = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

/** FlClash `matchIconNames` score: exact 3, contains 2 / 1, else 0. */
function iconNameScore(compact: string, compactTarget: string): number {
  if (compact === '' || compactTarget === '') {
    return 0;
  }
  if (compact === compactTarget) {
    return 3;
  }
  if (compact.length >= 3 && compactTarget.indexOf(compact) >= 0) {
    return 2;
  }
  if (compactTarget.length >= 3 && compact.indexOf(compactTarget) >= 0) {
    return 1;
  }
  return 0;
}

function findIconSet(sets: IconSet[], key: string): IconSet | null {
  const want: string = key.trim().toLowerCase();
  if (want === '') {
    return null;
  }
  for (let i = 0; i < sets.length; i++) {
    const s: IconSet = sets[i];
    if (s.name.trim().toLowerCase() === want || s.id.trim().toLowerCase() === want) {
      return s;
    }
  }
  const wantCompact: string = compactIconName(want);
  if (wantCompact === '') {
    return null;
  }
  for (let i = 0; i < sets.length; i++) {
    if (compactIconName(sets[i].name) === wantCompact) {
      return sets[i];
    }
  }
  return null;
}

/** `https://…/{name}.png` templates carried in an icon set's own URL. */
function setTemplateUrl(set: IconSet, iconName: string): string {
  const tpl: string = set.url.trim();
  if (tpl.indexOf('{name}') < 0) {
    return '';
  }
  const enc: string = encodeURIComponent(iconName);
  let out: string = '';
  let rest: string = tpl;
  while (rest.indexOf('{name}') >= 0) {
    const at: number = rest.indexOf('{name}');
    out += rest.substring(0, at) + enc;
    rest = rest.substring(at + 6);
  }
  return out + rest;
}

/**
 * Best icon URL over the icon sets with FlClash's compact-name scoring.
 * `setName` ('' = all sets) scopes the search to one set name or id;
 * `minScore` 3 = exact/compact name only, 1 = fuzzy like the picker.
 */
export function lookupIconInSets(sets: IconSet[], name: string, setName: string, minScore: number): string {
  const compactTarget: string = compactIconName(name);
  if (compactTarget === '') {
    return '';
  }
  let bestUrl: string = '';
  let bestScore: number = 0;
  let bestLen: number = 0;
  const wantSet: string = setName.trim().toLowerCase();
  for (let i = 0; i < sets.length; i++) {
    const set: IconSet = sets[i];
    if (wantSet !== '') {
      const sn: string = set.name.trim().toLowerCase();
      const sid: string = set.id.trim().toLowerCase();
      const setCompact: string = compactIconName(wantSet);
      if (sn !== wantSet && sid !== wantSet && compactIconName(set.name) !== setCompact) {
        continue;
      }
    }
    for (let j = 0; j < set.icons.length; j++) {
      const icon: IconSetIcon = set.icons[j];
      const compact: string = compactIconName(iconFileStem(icon.name));
      if (compact === '') {
        continue;
      }
      const score: number = iconNameScore(compact, compactTarget);
      if (score < minScore || score <= 0) {
        continue;
      }
      if (score > bestScore || (score === bestScore && (bestLen === 0 || compact.length < bestLen))) {
        bestScore = score;
        bestLen = compact.length;
        bestUrl = icon.url;
      }
    }
  }
  return bestUrl;
}

function resolveReference(iconName: string, sets: IconSet[], setName: string): ResolvedIcon {
  const out: ResolvedIcon = new ResolvedIcon();
  const nm: string = iconName.trim();
  if (nm === '') {
    return out;
  }
  if (setName !== '') {
    const set: IconSet | null = findIconSet(sets, setName);
    if (set !== null) {
      const tplUrl: string = setTemplateUrl(set, nm);
      if (tplUrl !== '') {
        out.kind = 'url';
        out.url = tplUrl;
        return out;
      }
    }
  }
  const found: string = lookupIconInSets(sets, nm, setName, 1);
  if (found !== '') {
    out.kind = 'url';
    out.url = found;
    return out;
  }
  // No icon set matched: the reference may still name a bundled media glyph
  // or an emoji (`name:bolt`, `name:🚀`).
  const mediaKey: string = bundledKeyForName(nm);
  if (mediaKey !== '') {
    out.kind = 'media';
    out.mediaKey = mediaKey;
    return out;
  }
  if (isEmojiOnly(nm)) {
    out.kind = 'text';
    out.text = nm;
    return out;
  }
  return out;
}

function isHttpUrl(raw: string): boolean {
  const lower: string = raw.toLowerCase();
  return lower.startsWith('http://') || lower.startsWith('https://');
}

/** Resolves a group `icon` string; `none` means draw the monogram fallback. */
export function resolveIcon(src: string, sets: IconSet[]): ResolvedIcon {
  const out: ResolvedIcon = new ResolvedIcon();
  const raw: string = src.trim();
  if (raw === '') {
    return out;
  }
  const lower: string = raw.toLowerCase();
  if (isHttpUrl(raw)) {
    out.kind = 'url';
    out.url = raw;
    return out;
  }
  if (lower.startsWith('data:image/')) {
    out.kind = 'url';
    out.url = raw;
    return out;
  }
  if (lower.startsWith('name:')) {
    return resolveReference(raw.substring(5), sets, '');
  }
  if (lower.startsWith('set:')) {
    const rest: string = raw.substring(4).trim();
    const slash: number = rest.indexOf('/');
    if (slash > 0) {
      return resolveReference(rest.substring(slash + 1), sets, rest.substring(0, slash));
    }
    return resolveReference(rest, sets, '');
  }
  if (raw.startsWith('@')) {
    const slash: number = raw.indexOf('/');
    if (slash > 1) {
      return resolveReference(raw.substring(slash + 1), sets, raw.substring(1, slash));
    }
    return resolveReference(raw.substring(1), sets, '');
  }
  // Bare value: bundled media name → emoji glyph → exact icon-set icon name.
  const mediaKey: string = bundledKeyForName(raw);
  if (mediaKey !== '') {
    out.kind = 'media';
    out.mediaKey = mediaKey;
    return out;
  }
  if (isEmojiOnly(raw)) {
    out.kind = 'text';
    out.text = raw;
    return out;
  }
  const exact: string = lookupIconInSets(sets, raw, '', 3);
  if (exact !== '') {
    out.kind = 'url';
    out.url = exact;
    return out;
  }
  return out;
}
