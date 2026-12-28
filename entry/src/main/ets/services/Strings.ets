/**
 * Localized string tables for FlClash for HarmonyOS.
 *
 * Data is generated from FlClash v0.9.7 `lib/l10n/l10n_{en,es,fr,ja,ko,ru,zh}.dart`
 * by `tools/gen_l10n.py` (see services/l10n/). Every key of FlClash's
 * AppLocalizations is available in all 7 locales; an unknown locale falls back
 * to English, an unknown key returns the key itself (visible in QA, never crashes).
 *
 * Template syntax (internal, produced by the generator):
 *   {0} {1} ...            positional argument
 *   {{ }} \|               literal { } |
 *   {?N|one=..|other=..}   plural select on argument N (CLDR categories,
 *                          fallback to `other` when a category is missing)
 *
 * Reactive use: read `Strings.t(...)` in build(); add
 * `@StorageProp('l10nRevision') l10nRevision: number = 0;` to a component to
 * re-render when the language changes.
 */
import { LocaleData } from './l10n/LocaleData';
export { K } from './l10n/Keys';

export type L10nArg = string | number | boolean;

export class LocaleInfo {
  code: string = '';
  label: string = '';

  constructor(code: string, label: string) {
    this.code = code;
    this.label = label;
  }
}

/** FlClash v0.9.7 supportedLocales, in the same order. */
const SUPPORTED_LOCALES: LocaleInfo[] = [
  new LocaleInfo('en', 'English'),
  new LocaleInfo('es', 'Español'),
  new LocaleInfo('fr', 'Français'),
  new LocaleInfo('ja', '日本語'),
  new LocaleInfo('ko', '한국어'),
  new LocaleInfo('ru', 'Русский'),
  new LocaleInfo('zh', '简体中文')
];

const FALLBACK_LOCALE: string = 'en';

class PluralSpan {
  argIndex: number = 0;
  end: number = 0;
  cases: Map<string, string> = new Map<string, string>();

  pick(count: number, locale: string): string {
    const cat: string = Strings.pluralCategory(count, locale);
    const exact: string | undefined = this.cases.get(cat);
    if (exact !== undefined) {
      return exact;
    }
    const other: string | undefined = this.cases.get('other');
    if (other !== undefined) {
      return other;
    }
    let first: string = '';
    this.cases.forEach((v: string) => {
      if (first === '') {
        first = v;
      }
    });
    return first;
  }
}

export class Strings {
  /** Preference value meaning "follow the system language". */
  static readonly SYSTEM: string = 'system';

  private static locale: string = FALLBACK_LOCALE;
  private static preference: string = 'system';
  private static tables: Map<string, Map<string, string>> = new Map<string, Map<string, string>>();
  private static revision: number = 0;

  // ---- Locale management --------------------------------------------------

  static supportedLocales(): LocaleInfo[] {
    return SUPPORTED_LOCALES;
  }

  static localeLabel(code: string): string {
    if (code === Strings.SYSTEM || code === '') {
      return '';
    }
    const info = Strings.findLocale(code);
    return info !== null ? info.label : code;
  }

  private static findLocale(code: string): LocaleInfo | null {
    for (let i = 0; i < SUPPORTED_LOCALES.length; i++) {
      if (SUPPORTED_LOCALES[i].code === code) {
        return SUPPORTED_LOCALES[i];
      }
    }
    return null;
  }

  static isSupported(code: string): boolean {
    return Strings.findLocale(code) !== null;
  }

  /**
   * Maps a raw tag ('zh_CN', 'zh-Hans-CN', 'en_US', 'ru-RU', ...) to one of
   * FlClash's 7 locale codes, or '' when unknown.
   */
  static matchLocale(raw: string): string {
    if (raw === '') {
      return '';
    }
    const lower: string = raw.toLowerCase();
    if (lower.indexOf('zh') === 0 || lower.indexOf('_zh') >= 0 || lower.indexOf('-zh') >= 0) {
      return 'zh';
    }
    for (let i = 0; i < SUPPORTED_LOCALES.length; i++) {
      const code: string = SUPPORTED_LOCALES[i].code;
      if (lower === code || lower.indexOf(code + '_') === 0 || lower.indexOf(code + '-') === 0) {
        return code;
      }
    }
    return '';
  }

  /** Normalizes a stored preference: 'system' or a supported locale code (else 'system'). */
  static normalizePreference(pref: string): string {
    if (pref === '' || pref === Strings.SYSTEM) {
      return Strings.SYSTEM;
    }
    const matched: string = Strings.matchLocale(pref);
    return matched !== '' ? matched : pref === 'en' ? 'en' : Strings.SYSTEM;
  }

  /** Current locale code in use ('en' | 'es' | 'fr' | 'ja' | 'ko' | 'ru' | 'zh'). */
  static current(): string {
    return Strings.locale;
  }

  /** Stored preference: 'system' or a locale code. */
  static preferenceValue(): string {
    return Strings.preference;
  }

  /**
   * Sets the preference. `pref` is 'system' or a locale code / raw tag.
   * `systemTag` is the device locale tag (only used for 'system').
   * Returns true when the effective locale changed.
   */
  static applyPreference(pref: string, systemTag: string): boolean {
    const normalized: string = Strings.normalizePreference(pref);
    Strings.preference = normalized;
    let resolved: string = FALLBACK_LOCALE;
    if (normalized !== Strings.SYSTEM) {
      resolved = normalized;
    } else {
      const matched: string = Strings.matchLocale(systemTag);
      resolved = matched !== '' ? matched : FALLBACK_LOCALE;
    }
    return Strings.setLocale(resolved);
  }

  /** Sets the effective locale directly. Returns true when it changed. */
  static setLocale(code: string): boolean {
    const next: string = Strings.isSupported(code) ? code : FALLBACK_LOCALE;
    const changed: boolean = next !== Strings.locale;
    Strings.locale = next;
    if (changed) {
      Strings.revision++;
      AppStorage.setOrCreate('l10nRevision', Strings.revision);
      AppStorage.setOrCreate('l10nLocale', next);
    }
    return changed;
  }

  // ---- Lookup -------------------------------------------------------------

  private static tableFor(locale: string): Map<string, string> {
    let table: Map<string, string> | undefined = Strings.tables.get(locale);
    if (table !== undefined) {
      return table;
    }
    let entries: string[] = [];
    if (locale === 'en') {
      entries = LocaleData.EN();
    } else if (locale === 'es') {
      entries = LocaleData.ES();
    } else if (locale === 'fr') {
      entries = LocaleData.FR();
    } else if (locale === 'ja') {
      entries = LocaleData.JA();
    } else if (locale === 'ko') {
      entries = LocaleData.KO();
    } else if (locale === 'ru') {
      entries = LocaleData.RU();
    } else if (locale === 'zh') {
      entries = LocaleData.ZH();
    }
    const map: Map<string, string> = new Map<string, string>();
    for (let i = 0; i < entries.length; i++) {
      const entry: string = entries[i];
      const sep: number = entry.indexOf('\u0001');
      if (sep > 0) {
        map.set(entry.substring(0, sep), entry.substring(sep + 1));
      }
    }
    // HarmonyOS-only settings are outside the generated upstream tables.
    if (locale === 'en') {
      map.set('keepAliveTitle', "Location-assisted keepalive");
      map.set('keepAliveHint', "Uses approximate location while VPN is connected. No coordinates saved or shared. May use more battery.");
      map.set('keepAliveRunning', "Location task active until VPN disconnects.");
      map.set('keepAlivePermission', "Enable location services and allow approximate location, then retry.");
      map.set('keepAliveCancelled', "System cancelled the task. Keepalive is off.");
      map.set('keepAliveFailed', "Location task error. Check location access and system settings.");
    }
    if (locale === 'zh') {
      map.set('keepAliveTitle', "定位辅助保活");
      map.set('keepAliveHint', "VPN 连接时持续使用模糊定位，不保存或上传坐标。可能增加耗电。");
      map.set('keepAliveRunning', "定位任务运行中，断开 VPN 后自动停止。");
      map.set('keepAlivePermission', "请开启系统定位并允许模糊定位后重试。");
      map.set('keepAliveCancelled', "系统已取消定位任务，开关已关闭。");
      map.set('keepAliveFailed', "定位任务异常，请检查定位权限和系统设置。");
    }
    Strings.tables.set(locale, map);
    return map;
  }

  /** Raw template for a key in the current locale (falls back to en, then key). */
  static template(key: string): string {
    const table: Map<string, string> = Strings.tableFor(Strings.locale);
    const value: string | undefined = table.get(key);
    if (value !== undefined) {
      return value;
    }
    if (Strings.locale !== FALLBACK_LOCALE) {
      const enTable: Map<string, string> = Strings.tableFor(FALLBACK_LOCALE);
      const enValue: string | undefined = enTable.get(key);
      if (enValue !== undefined) {
        return enValue;
      }
    }
    return key;
  }

  static has(key: string): boolean {
    return Strings.tableFor(Strings.locale).has(key) || Strings.tableFor(FALLBACK_LOCALE).has(key);
  }

  /** Translates `key`, substituting positional args and plural categories. */
  static t(key: string, args?: L10nArg[]): string {
    const tpl: string = Strings.template(key);
    if (args === undefined || args.length === 0) {
      if (tpl.indexOf('{') < 0 && tpl.indexOf('\\') < 0) {
        return tpl;
      }
      return Strings.format(tpl, []);
    }
    return Strings.format(tpl, args);
  }

  /** Number of keys available (en table). */
  static keyCount(): number {
    return Strings.tableFor(FALLBACK_LOCALE).size;
  }

  // ---- Template formatting ------------------------------------------------

  private static argString(args: L10nArg[], index: number): string {
    if (index < 0 || index >= args.length) {
      return '';
    }
    return String(args[index]);
  }

  static pluralCategory(count: number, locale: string): string {
    const abs: number = Math.abs(count);
    const i: number = Math.floor(abs);
    const isInt: boolean = abs === i;
    if (locale === 'zh' || locale === 'ja' || locale === 'ko') {
      return 'other';
    }
    if (locale === 'ru') {
      if (!isInt) {
        return 'other';
      }
      const m10: number = i % 10;
      const m100: number = i % 100;
      if (m10 === 1 && m100 !== 11) {
        return 'one';
      }
      if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) {
        return 'few';
      }
      return 'many';
    }
    if (locale === 'fr') {
      return i === 0 || i === 1 ? 'one' : 'other';
    }
    // en, es
    return isInt && i === 1 ? 'one' : 'other';
  }

  /** Formats a template. Exposed for tests. */
  static format(tpl: string, args: L10nArg[]): string {
    let out: string = '';
    let i: number = 0;
    const len: number = tpl.length;
    while (i < len) {
      const c: string = tpl[i];
      if (c === '\\' && i + 1 < len) {
        out += tpl[i + 1];
        i += 2;
        continue;
      }
      if (c === '{') {
        const next: string = i + 1 < len ? tpl[i + 1] : '';
        if (next === '{') {
          out += '{';
          i += 2;
          continue;
        }
        if (next === '?') {
          const res: PluralSpan = Strings.scanPlural(tpl, i);
          const count: number = Number(Strings.argString(args, res.argIndex));
          out += Strings.format(res.pick(Number.isNaN(count) ? 0 : count, Strings.locale), args);
          i = res.end;
          continue;
        }
        const close: number = tpl.indexOf('}', i);
        if (close > i) {
          const num: number = Number(tpl.substring(i + 1, close));
          if (!Number.isNaN(num)) {
            out += Strings.argString(args, num);
            i = close + 1;
            continue;
          }
        }
        out += c;
        i++;
        continue;
      }
      if (c === '}' && i + 1 < len && tpl[i + 1] === '}') {
        out += '}';
        i += 2;
        continue;
      }
      out += c;
      i++;
    }
    return out;
  }

  /** Scans a `{?N|cat=tpl|...}` plural token starting at `start` (the '{'). */
  private static scanPlural(tpl: string, start: number): PluralSpan {
    const span: PluralSpan = new PluralSpan();
    const len: number = tpl.length;
    let i: number = start + 2;
    let nStr: string = '';
    while (i < len && tpl[i] !== '|') {
      nStr += tpl[i];
      i++;
    }
    span.argIndex = Number(nStr);
    if (Number.isNaN(span.argIndex)) {
      span.argIndex = 0;
    }
    if (i < len) {
      i++; // skip |
    }
    let key: string = '';
    let val: string = '';
    let depth: number = 1;
    let readingKey: boolean = true;
    while (i < len) {
      const c: string = tpl[i];
      if (c === '\\' && i + 1 < len) {
        if (readingKey) {
          i += 2;
          continue;
        }
        val += c + tpl[i + 1];
        i += 2;
        continue;
      }
      if (readingKey) {
        if (c === '=') {
          readingKey = false;
        } else {
          key += c;
        }
        i++;
        continue;
      }
      if (c === '{') {
        if (i + 1 < len && tpl[i + 1] === '{') {
          val += '{{';
          i += 2;
          continue;
        }
        depth++;
        val += c;
        i++;
        continue;
      }
      if (c === '}') {
        depth--;
        if (depth === 0) {
          span.cases.set(key, val);
          i++;
          break;
        }
        val += c;
        i++;
        continue;
      }
      if (c === '|' && depth === 1) {
        span.cases.set(key, val);
        key = '';
        val = '';
        readingKey = true;
        i++;
        continue;
      }
      val += c;
      i++;
    }
    span.end = i;
    return span;
  }
}
