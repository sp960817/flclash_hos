/**
 * Theme state for the FlClash-for-HarmonyOS shell (port of FlClash v0.9.7
 * `ThemeProps` + `views/theme.dart` / `theme_color.dart` / `theme_text_scale.dart`).
 *
 * Stored prefs (SettingsStore, prefs.json):
 *   theme.mode, theme.pureBlack, theme.primaryColor, theme.primaryColors (JSON array),
 *   theme.colorStyle, theme.navigationBarStyle, theme.tabAnimation, theme.liquidGlass,
 *   theme.filledPrefixIcons, theme.sidebarBlur, theme.fontFamily,
 *   theme.textScaleEnabled, theme.textScale, locale
 *
 * Reactive contract: ThemeManager publishes a `ThemeSnapshot` (class instance,
 * carries every pref + resolved `ThemeColors`) to AppStorage key `'theme'`.
 * Components read it with
 *   `@StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();`
 * and re-render when a preference changes or the system dark/light mode flips.
 *
 * Dark mode is applied for real: `ApplicationContext.setColorMode` switches the
 * app's resource qualifier, so `$r('app.color.*')` (light + resources/dark
 * override) follows `themeMode` (system/light/dark). Seed color + colorStyle
 * (vivid / tinted / soft / monochrome) drive the computed `ThemeColors` palette
 * (OKLab tonal palette following FlClash's surface levels and seeded scheme)
 * used by components/common/*. Design tokens for type, radii and spacing live
 * in ThemeType / ThemeRadius / ThemeSpace. Legacy views that still use
 * $r('app.color.*') keep the static seed (#F44847) until rewritten on the kit.
 *
 * Honest notes on cosmetic-only FlClash knobs:
 *  - liquidGlass (none/standard/ultra): drives the API 26 ImmersiveMaterial on
 *    the floating tab bar in Shell; hardware without material support falls
 *    back to the solid floating surface. sidebarBlur stays desktop-only.
 *  - filledPrefixIcons: stored and exposed; the kit ignores it unless a
 *    component opts in (no icon-font prefix set on HarmonyOS).
 *  - fontFamily: stored and applied by components/common/* via
 *    `Text.fontFamily(theme.fontFamily)`; ArkUI cannot globally override the
 *    font family of existing $r-based views.
 *  - textScale: applied by the kit via `theme.scaled(px)`; does not resize
 *    legacy views or system dialogs.
 */
import { AbilityConstant, common, Configuration, ConfigurationConstant, EnvironmentCallback } from '@kit.AbilityKit';
import { resourceManager } from '@kit.LocalizationKit';
import { SettingsStore } from './SettingsStore';
import { Strings } from './Strings';

export const THEME_STORAGE_KEY: string = 'theme';
export const MIN_TEXT_SCALE: number = 0.8;
export const MAX_TEXT_SCALE: number = 1.4;
export const DEFAULT_PRIMARY_COLOR: string = '#F44847';

/** FlClash v0.9.7 `defaultPrimaryColors` (constant.dart), ARGB → #RRGGBB. */
const DEFAULT_PRIMARY_COLORS: string[] = [
  '#F44847',
  '#007AFF',
  '#CB30E0',
  '#FF2D55',
  '#FF8D28',
  '#FFCC00',
  '#34C759',
  '#8E8E93'
];

export class ThemePrefs {
  themeMode: string = 'system'; // system | light | dark
  pureBlack: boolean = false;
  primaryColor: string = DEFAULT_PRIMARY_COLOR;
  primaryColors: string[] = DEFAULT_PRIMARY_COLORS.slice();
  colorStyle: string = 'vivid'; // vivid | tinted | soft | monochrome
  navigationBarStyle: string = 'floating'; // floating | docked
  tabAnimation: string = 'fade'; // slide | fade (FlClash default: fade)
  liquidGlass: string = 'none'; // none | standard | ultra (API 26 floating tab material)
  filledPrefixIcons: boolean = false;
  sidebarBlur: boolean = false; // stored only
  fontFamily: string = '';
  textScaleEnabled: boolean = false;
  textScale: number = 1.0;
  locale: string = 'system'; // system | en | es | fr | ja | ko | ru | zh
}

/** Design tokens: iOS-style type scale (FlClash prism_ui AppTextStyle). */
export class ThemeType {
  static readonly DISPLAY: number = 34;
  static readonly LARGE_TITLE: number = 34;
  static readonly TITLE_1: number = 28;
  static readonly TITLE_2: number = 22;
  static readonly TITLE_3: number = 20;
  static readonly HEADLINE: number = 17;
  static readonly BODY: number = 17;
  static readonly CALLOUT: number = 16;
  static readonly SUBHEADLINE: number = 15;
  static readonly FOOTNOTE: number = 13;
  static readonly CAPTION_1: number = 12;
  static readonly CAPTION_2: number = 11;
  static readonly LINE_BODY: number = 22;
  static readonly LINE_SUBHEADLINE: number = 20;
  static readonly LINE_FOOTNOTE: number = 18;
  static readonly LINE_TITLE_3: number = 25;
}

/** Shared radii for cards, overlays and controls. */
export class ThemeRadius {
  static readonly XS: number = 8;
  static readonly SM: number = 10;
  static readonly MD: number = 14;
  static readonly LG: number = 18;
  static readonly XL: number = 24;
  static readonly XXL: number = 30;
  static readonly CARD: number = 18;
  static readonly SHEET: number = 32;
  static readonly ALERT: number = 24;
  static readonly PILL: number = 999;
}

/** Design tokens: spacing (FlClash surfaces / iOS inset-grouped list). */
export class ThemeSpace {
  static readonly PAGE: number = 16;
  static readonly CARD: number = 12;
  static readonly ROW_H: number = 4;
  static readonly ROW_ONE_LINE: number = 15;
  static readonly ROW_TWO_LINE: number = 10;
  static readonly SECTION_TOP: number = 14;
  static readonly SECTION_BOTTOM: number = 8;
}

/**
 * Resolved palette, following FlClash's surface levels (`.agents/surfaces.md`):
 *   background = page (light tone 96 / dark tone 6)
 *   surface = card (light 100 (tinted 98) / dark 15)
 *   surfaceContainer = block / field (light 92 / dark 21)
 *   surfaceContainerHigh = inset (light 90 / dark 27)
 */
export class ThemeColors {
  isDark: boolean = false;
  background: string = '#F2ECEC';
  onBackground: string = '#1F1A1A';
  surface: string = '#FDF8F7';
  onSurface: string = '#1F1A1A';
  surfaceContainer: string = '#ECE7E6';
  surfaceContainerHigh: string = '#E6E1E0';
  onSurfaceVariant: string = '#726B6B';
  outline: string = '#908A89';
  outlineVariant: string = '#DCD5D4';
  primary: string = '#F14544';
  onPrimary: string = '#FFFFFF';
  primaryContainer: string = '#FED8D4';
  onPrimaryContainer: string = '#241817';
  error: string = '#BA1A1A';
  onError: string = '#FFFFFF';
  success: string = '#107647';
  warning: string = '#A65B00';
  scrim: string = '#33000000';
  divider: string = '#241F1A1A';
}

export class ThemeSnapshot {
  revision: number = 0;
  themeMode: string = 'system';
  isDark: boolean = false;
  pureBlack: boolean = false;
  colorStyle: string = 'vivid';
  primaryColor: string = DEFAULT_PRIMARY_COLOR;
  primaryColors: string[] = [];
  navigationBarStyle: string = 'floating';
  tabAnimation: string = 'fade';
  liquidGlass: string = 'none';
  filledPrefixIcons: boolean = false;
  sidebarBlur: boolean = false;
  fontFamily: string = '';
  textScaleEnabled: boolean = false;
  textScale: number = 1.0;
  locale: string = 'system';
  colors: ThemeColors = new ThemeColors();

  /** Applies textScale when enabled. Kit components call this for font sizes. */
  scaled(base: number): number {
    if (!this.textScaleEnabled) {
      return base;
    }
    return Math.round(base * this.textScale * 10) / 10;
  }

  navFloating(): boolean {
    return this.navigationBarStyle !== 'docked';
  }

  /** Surface that sits on the page (card fill). */
  cardColor(): string {
    return this.colors.surface;
  }

  /** What floats over content: menus, dialogs, the mobile dock. */
  floatingColor(): string {
    return this.isDark ? this.colors.surfaceContainerHigh : this.colors.surface;
  }

  /** Sheet panel: the page level in both modes, so cards stand apart from it. */
  sheetColor(): string {
    return this.colors.background;
  }
}

// ---- Color math (sRGB <-> OKLab, tonal palette) -----------------------------

class Rgb {
  r: number = 0;
  g: number = 0;
  b: number = 0;
}

class Lab {
  l: number = 0;
  a: number = 0;
  b: number = 0;
}

function clamp01(v: number): number {
  if (v < 0) {
    return 0;
  }
  if (v > 1) {
    return 1;
  }
  return v;
}

function srgbToLinear(c: number): number {
  if (c <= 0.04045) {
    return c / 12.92;
  }
  return Math.pow((c + 0.055) / 1.055, 2.4);
}

function linearToSrgb(c: number): number {
  if (c <= 0.0031308) {
    return 12.92 * c;
  }
  return 1.055 * Math.pow(c, 1 / 2.4) - 0.055;
}

function hexNibble(ch: string): number {
  const code: number = ch.charCodeAt(0);
  if (code >= 48 && code <= 57) {
    return code - 48;
  }
  if (code >= 97 && code <= 102) {
    return code - 87;
  }
  if (code >= 65 && code <= 70) {
    return code - 55;
  }
  return -1;
}

/** Validates #RRGGBB (or #AARRGGBB, alpha ignored for seeds) and returns #RRGGBB or ''. */
export function normalizeHexColor(input: string): string {
  let s: string = input.trim().toUpperCase();
  if (s.indexOf('#') === 0) {
    s = s.substring(1);
  }
  if (s.length === 8) {
    s = s.substring(2);
  }
  if (s.length !== 6) {
    return '';
  }
  for (let i = 0; i < 6; i++) {
    if (hexNibble(s[i]) < 0) {
      return '';
    }
  }
  return '#' + s;
}

function hexToRgb(hex: string): Rgb {
  const norm: string = normalizeHexColor(hex);
  const out: Rgb = new Rgb();
  if (norm === '') {
    return out;
  }
  out.r = (hexNibble(norm[1]) * 16 + hexNibble(norm[2])) / 255;
  out.g = (hexNibble(norm[3]) * 16 + hexNibble(norm[4])) / 255;
  out.b = (hexNibble(norm[5]) * 16 + hexNibble(norm[6])) / 255;
  return out;
}

function rgbToHex(c: Rgb): string {
  const toByte = (v: number): number => {
    return Math.round(clamp01(v) * 255);
  };
  const h2 = (v: number): string => {
    const s: string = v.toString(16).toUpperCase();
    return s.length < 2 ? '0' + s : s;
  };
  return '#' + h2(toByte(c.r)) + h2(toByte(c.g)) + h2(toByte(c.b));
}

function rgbToOklab(c: Rgb): Lab {
  const r: number = srgbToLinear(c.r);
  const g: number = srgbToLinear(c.g);
  const b: number = srgbToLinear(c.b);
  const l: number = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b;
  const m: number = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b;
  const s: number = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b;
  const l3: number = Math.cbrt(l);
  const m3: number = Math.cbrt(m);
  const s3: number = Math.cbrt(s);
  const out: Lab = new Lab();
  out.l = 0.2104542553 * l3 + 0.7936177850 * m3 - 0.0040720468 * s3;
  out.a = 1.9779984951 * l3 - 2.4285922050 * m3 + 0.4505937099 * s3;
  out.b = 0.0259040371 * l3 + 0.7827717662 * m3 - 0.8086757660 * s3;
  return out;
}

/** OKLab → linear sRGB. Returns false when out of [0,1] gamut. */
function oklabToLinear(lab: Lab, out: Rgb): boolean {
  const l3: number = lab.l + 0.3963377774 * lab.a + 0.2158037573 * lab.b;
  const m3: number = lab.l - 0.1055613458 * lab.a - 0.0638541728 * lab.b;
  const s3: number = lab.l - 0.0894841775 * lab.a - 1.2914855480 * lab.b;
  const l: number = l3 * l3 * l3;
  const m: number = m3 * m3 * m3;
  const s: number = s3 * s3 * s3;
  out.r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
  out.g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
  out.b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
  const eps: number = 0.0001;
  return out.r >= -eps && out.r <= 1 + eps && out.g >= -eps && out.g <= 1 + eps && out.b >= -eps && out.b <= 1 + eps;
}

function seedChroma(seed: Lab): number {
  return Math.sqrt(seed.a * seed.a + seed.b * seed.b);
}

/** Gamut-fits an OKLab color by scaling its chroma down. */
function labColor(lightness: number, a: number, b: number): string {
  const out: Rgb = new Rgb();
  const tryLab: Lab = new Lab();
  let k: number = 1;
  for (let i = 0; i < 24; i++) {
    tryLab.l = lightness;
    tryLab.a = a * k;
    tryLab.b = b * k;
    if (oklabToLinear(tryLab, out)) {
      out.r = linearToSrgb(clamp01(out.r));
      out.g = linearToSrgb(clamp01(out.g));
      out.b = linearToSrgb(clamp01(out.b));
      return rgbToHex(out);
    }
    k = k * 0.85;
  }
  const gray: Rgb = new Rgb();
  gray.r = linearToSrgb(clamp01(lightness * lightness));
  gray.g = gray.r;
  gray.b = gray.r;
  return rgbToHex(gray);
}

/** CIE L* tone (0-100, Material's scale) to an OKLab lightness. */
function toneLightness(tone: number): number {
  const t: number = Math.max(0, Math.min(100, tone));
  const y: number = t <= 8 ? t / 903.3 : Math.pow((t + 16) / 116, 3);
  return Math.cbrt(Math.max(0, y));
}

/** A tone of the seed's palette with its absolute chroma capped. */
function toneColor(seed: Lab, tone: number, chromaCap: number): string {
  const hue: number = Math.atan2(seed.b, seed.a);
  const c: number = Math.min(seedChroma(seed), chromaCap);
  return labColor(toneLightness(tone), Math.cos(hue) * c, Math.sin(hue) * c);
}

/** Vivid / tinted keep the seed as primary, clamped to keep text contrast. */
function clampedSeedPrimary(seed: Lab, isDark: boolean, chroma: number): string {
  const low: number = isDark ? 0.64 : 0.40;
  const high: number = isDark ? 0.82 : 0.64;
  let l: number = seed.l;
  if (l < low) {
    l = low;
  } else if (l > high) {
    l = high;
  }
  const k: number = seedChroma(seed) > 0 ? Math.min(1, chroma / seedChroma(seed)) : 0;
  return labColor(l, seed.a * k, seed.b * k);
}

/** Soft takes Material's muted tonal primary at tone 40 / 80. */
function softPrimary(seed: Lab, isDark: boolean): string {
  const hue: number = Math.atan2(seed.b, seed.a);
  const c: number = Math.min(seedChroma(seed) * 0.75, 0.12);
  return labColor(isDark ? 0.80 : 0.40, Math.cos(hue) * c, Math.sin(hue) * c);
}

/** WCAG relative luminance of a #RRGGBB color. */
export function relativeLuminance(hex: string): number {
  const c: Rgb = hexToRgb(hex);
  return 0.2126 * srgbToLinear(c.r) + 0.7152 * srgbToLinear(c.g) + 0.0722 * srgbToLinear(c.b);
}

/**
 * Black or white ink with the higher WCAG contrast on `background`.
 * The crossover at 0.179 is where black and white reach equal contrast
 * (about 4.6:1), so every seed meets AA.
 */
export function contrastInk(background: string): string {
  return relativeLuminance(background) > 0.179 ? '#000000' : '#FFFFFF';
}

function withAlpha(hex: string, alpha: number): string {
  const norm: string = normalizeHexColor(hex);
  if (norm === '') {
    return '#00000000';
  }
  let a: string = Math.round(clamp01(alpha) * 255).toString(16).toUpperCase();
  if (a.length < 2) {
    a = '0' + a;
  }
  return '#' + a + norm.substring(1);
}

/** Builds the resolved color set for a seed / dark / pureBlack / colorStyle combination. */
export function buildThemeColors(seedHex: string, isDark: boolean, pureBlack: boolean, colorStyle: string): ThemeColors {
  const c: ThemeColors = new ThemeColors();
  const seedNorm: string = normalizeHexColor(seedHex);
  const seed: Lab = rgbToOklab(hexToRgb(seedNorm === '' ? DEFAULT_PRIMARY_COLOR : seedNorm));
  const sc: number = seedChroma(seed);
  const mono: boolean = colorStyle === 'monochrome';
  const tinted: boolean = colorStyle === 'tinted';
  const soft: boolean = colorStyle === 'soft';
  const surfaceCap: number = mono ? 0 : (tinted ? 0.014 : 0.002);
  const inkCap: number = mono ? 0 : 0.004;
  c.isDark = isDark;

  if (mono) {
    c.primary = isDark ? '#FFFFFF' : '#000000';
    c.primaryContainer = isDark ? '#3A3A3A' : '#E4E4E4';
    c.onPrimaryContainer = isDark ? '#F2F2F2' : '#1A1A1A';
  } else if (soft) {
    c.primary = softPrimary(seed, isDark);
    c.primaryContainer = toneColor(seed, isDark ? 30 : 90, Math.min(sc, 0.05));
    c.onPrimaryContainer = toneColor(seed, isDark ? 90 : 10, Math.min(sc, 0.02));
  } else {
    c.primary = clampedSeedPrimary(seed, isDark, sc);
    c.primaryContainer = toneColor(seed, isDark ? 30 : 90, Math.min(sc, 0.05));
    c.onPrimaryContainer = toneColor(seed, isDark ? 90 : 10, Math.min(sc, 0.02));
  }
  c.onPrimary = contrastInk(c.primary);

  if (isDark) {
    c.background = pureBlack ? '#000000' : toneColor(seed, 6, surfaceCap);
    c.surface = pureBlack ? '#141414' : toneColor(seed, 15, surfaceCap);
    c.surfaceContainer = pureBlack ? '#1F1F1F' : toneColor(seed, 21, surfaceCap);
    c.surfaceContainerHigh = pureBlack ? '#2A2A2A' : toneColor(seed, 27, surfaceCap);
    c.onBackground = pureBlack ? '#F2F2F2' : toneColor(seed, 94, inkCap);
    c.onSurface = c.onBackground;
    c.onSurfaceVariant = pureBlack ? '#A8A8AC' : toneColor(seed, 72, inkCap);
    c.outline = pureBlack ? '#7A7A7E' : toneColor(seed, 62, inkCap);
    c.outlineVariant = pureBlack ? '#333336' : toneColor(seed, 30, inkCap);
    c.error = '#FFB4AB';
    c.onError = '#690005';
    c.success = '#6DD58C';
    c.warning = '#FFB86B';
    c.scrim = '#7A000000';
  } else {
    c.background = toneColor(seed, 96, surfaceCap);
    c.surface = tinted ? toneColor(seed, 98, surfaceCap) : '#FFFFFF';
    c.surfaceContainer = toneColor(seed, 92, surfaceCap);
    c.surfaceContainerHigh = toneColor(seed, 90, surfaceCap);
    c.onBackground = toneColor(seed, 10, inkCap);
    c.onSurface = c.onBackground;
    c.onSurfaceVariant = toneColor(seed, 42, inkCap);
    c.outline = toneColor(seed, 58, inkCap);
    c.outlineVariant = toneColor(seed, 86, inkCap);
    c.error = '#BA1A1A';
    c.onError = '#FFFFFF';
    c.success = '#107647';
    c.warning = '#A65B00';
    c.scrim = '#33000000';
  }
  c.divider = withAlpha(c.onSurface, isDark ? 0.14 : 0.10);
  return c;
}

// ---- Environment callback ---------------------------------------------------

// ---- ThemeManager -----------------------------------------------------------

export class ThemeManager {
  private static instance: ThemeManager | null = null;

  static get(): ThemeManager {
    if (ThemeManager.instance === null) {
      ThemeManager.instance = new ThemeManager();
    }
    return ThemeManager.instance;
  }

  private prefs: ThemePrefs = new ThemePrefs();
  private snapshotValue: ThemeSnapshot = new ThemeSnapshot();
  private revision: number = 0;
  private systemDark: boolean = false;
  private systemLocaleTag: string = '';
  private appContext: common.ApplicationContext | null = null;
  private envCallbackId: number = -1;
  private initialized: boolean = false;
  /**
   * Last ColorMode handed to ApplicationContext.setColorMode (-1 = never).
   * setColorMode fires an 'environment' configuration callback; calling it on
   * every apply() made onSystemConfiguration → apply() → setColorMode a tight
   * feedback loop (hundreds of onConfigurationUpdate / full rebuilds per
   * second) that starved JS timers. Only call it when the requested mode
   * actually changes.
   */
  private appliedColorMode: number = -1;
  /** Re-entrancy guard for apply() (setColorMode may re-enter synchronously). */
  private applying: boolean = false;

  /** Snapshot with default prefs + computed colors (cheap; for @StorageProp initializers). */
  static defaultSnapshot(): ThemeSnapshot {
    return ThemeManager.buildSnapshot(new ThemePrefs(), false, 0);
  }

  private static buildSnapshot(prefs: ThemePrefs, systemDark: boolean, revision: number): ThemeSnapshot {
    const snap: ThemeSnapshot = new ThemeSnapshot();
    snap.revision = revision;
    snap.themeMode = prefs.themeMode;
    snap.isDark = prefs.themeMode === 'dark' || (prefs.themeMode === 'system' && systemDark);
    snap.pureBlack = prefs.pureBlack;
    snap.colorStyle = prefs.colorStyle;
    snap.primaryColor = prefs.primaryColor;
    snap.primaryColors = prefs.primaryColors.slice();
    snap.navigationBarStyle = prefs.navigationBarStyle;
    snap.tabAnimation = prefs.tabAnimation;
    snap.liquidGlass = prefs.liquidGlass;
    snap.filledPrefixIcons = prefs.filledPrefixIcons;
    snap.sidebarBlur = prefs.sidebarBlur;
    snap.fontFamily = prefs.fontFamily;
    snap.textScaleEnabled = prefs.textScaleEnabled;
    snap.textScale = prefs.textScale;
    snap.locale = prefs.locale;
    snap.colors = buildThemeColors(prefs.primaryColor, snap.isDark, prefs.pureBlack, prefs.colorStyle);
    return snap;
  }

  /**
   * Loads prefs, applies color mode + locale + palette, starts listening for
   * system dark/light and language changes. Idempotent.
   */
  init(filesDir: string, appContext: common.ApplicationContext | null): void {
    if (this.initialized) {
      return;
    }
    this.initialized = true;
    this.appContext = appContext;
    const store: SettingsStore = SettingsStore.get();
    store.init(filesDir);
    this.readSystemConfig();
    this.loadPrefs(store);
    this.registerEnvironment();
    this.apply();
  }

  isInitialized(): boolean {
    return this.initialized;
  }

  private readSystemConfig(): void {
    if (this.appContext === null) {
      return;
    }
    try {
      const config: resourceManager.Configuration = this.appContext.resourceManager.getConfigurationSync();
      this.systemDark = config.colorMode === resourceManager.ColorMode.DARK;
      this.systemLocaleTag = config.locale;
    } catch (err) {
      // keep defaults: light system, en fallback
    }
  }

  private registerEnvironment(): void {
    if (this.appContext === null || this.envCallbackId >= 0) {
      return;
    }
    try {
      const manager: ThemeManager = this;
      const callback: EnvironmentCallback = {
        onConfigurationUpdated: (config: Configuration): void => {
          manager.onSystemConfiguration(config);
        },
        onMemoryLevel: (_level: AbilityConstant.MemoryLevel): void => {
          // not used
        }
      };
      this.envCallbackId = this.appContext.on('environment', callback);
    } catch (err) {
      this.envCallbackId = -1;
    }
  }

  private loadPrefs(store: SettingsStore): void {
    const p: ThemePrefs = new ThemePrefs();
    const mode: string = store.getString('theme.mode', p.themeMode);
    p.themeMode = mode === 'light' || mode === 'dark' || mode === 'system' ? mode : 'system';
    p.pureBlack = store.getBoolean('theme.pureBlack', p.pureBlack);
    const pc: string = normalizeHexColor(store.getString('theme.primaryColor', p.primaryColor));
    p.primaryColor = pc !== '' ? pc : DEFAULT_PRIMARY_COLOR;
    const palette: string = store.getString('theme.primaryColors', '');
    if (palette !== '') {
      try {
        const parsed = JSON.parse(palette) as string[];
        if (Array.isArray(parsed) && parsed.length > 0) {
          const clean: string[] = [];
          for (let i = 0; i < parsed.length; i++) {
            const h: string = normalizeHexColor(parsed[i]);
            if (h !== '' && clean.indexOf(h) < 0) {
              clean.push(h);
            }
          }
          if (clean.length > 0) {
            p.primaryColors = clean;
          }
        }
      } catch (err) {
        // keep defaults
      }
    }
    const style: string = store.getString('theme.colorStyle', p.colorStyle);
    p.colorStyle = style === 'vivid' || style === 'tinted' || style === 'soft' || style === 'monochrome' ? style : 'vivid';
    const nav: string = store.getString('theme.navigationBarStyle', p.navigationBarStyle);
    p.navigationBarStyle = nav === 'docked' || nav === 'floating' ? nav : 'floating';
    const tabAnim: string = store.getString('theme.tabAnimation', p.tabAnimation);
    p.tabAnimation = tabAnim === 'fade' || tabAnim === 'slide' ? tabAnim : 'fade';
    const glass: string = store.getString('theme.liquidGlass', p.liquidGlass);
    p.liquidGlass = glass === 'standard' || glass === 'ultra' || glass === 'none' ? glass : 'none';
    p.filledPrefixIcons = store.getBoolean('theme.filledPrefixIcons', p.filledPrefixIcons);
    p.sidebarBlur = store.getBoolean('theme.sidebarBlur', p.sidebarBlur);
    p.fontFamily = store.getString('theme.fontFamily', p.fontFamily);
    p.textScaleEnabled = store.getBoolean('theme.textScaleEnabled', p.textScaleEnabled);
    const scale: number = store.getNumber('theme.textScale', p.textScale);
    p.textScale = ThemeManager.clampScale(scale);
    p.locale = Strings.normalizePreference(store.getString('locale', Strings.SYSTEM));
    this.prefs = p;
  }

  // SettingsStore persists synchronously per key. Compare with the last
  // published snapshot so the first edit does not write every default.
  private commitPrefs(): void {
    const store: SettingsStore = SettingsStore.get();
    const prev: ThemeSnapshot = this.snapshotValue;
    let changed: boolean = false;
    const save = (key: string, before: string | number | boolean, after: string | number | boolean): void => {
      if (before === after) {
        return;
      }
      changed = true;
      if (!store.isReady()) {
        return;
      }
      if (typeof after === 'string') {
        store.setString(key, after);
      } else if (typeof after === 'boolean') {
        store.setBoolean(key, after);
      } else {
        store.setNumber(key, after);
      }
    };
    save('theme.mode', prev.themeMode, this.prefs.themeMode);
    save('theme.pureBlack', prev.pureBlack, this.prefs.pureBlack);
    save('theme.primaryColor', prev.primaryColor, this.prefs.primaryColor);
    save('theme.primaryColors', JSON.stringify(prev.primaryColors), JSON.stringify(this.prefs.primaryColors));
    save('theme.colorStyle', prev.colorStyle, this.prefs.colorStyle);
    save('theme.navigationBarStyle', prev.navigationBarStyle, this.prefs.navigationBarStyle);
    save('theme.tabAnimation', prev.tabAnimation, this.prefs.tabAnimation);
    save('theme.liquidGlass', prev.liquidGlass, this.prefs.liquidGlass);
    save('theme.filledPrefixIcons', prev.filledPrefixIcons, this.prefs.filledPrefixIcons);
    save('theme.sidebarBlur', prev.sidebarBlur, this.prefs.sidebarBlur);
    save('theme.fontFamily', prev.fontFamily, this.prefs.fontFamily);
    save('theme.textScaleEnabled', prev.textScaleEnabled, this.prefs.textScaleEnabled);
    save('theme.textScale', prev.textScale, this.prefs.textScale);
    save('locale', prev.locale, this.prefs.locale);
    if (changed) {
      this.apply();
    }
  }

  private static clampScale(scale: number): number {
    if (Number.isNaN(scale) || scale < MIN_TEXT_SCALE) {
      return MIN_TEXT_SCALE;
    }
    if (scale > MAX_TEXT_SCALE) {
      return MAX_TEXT_SCALE;
    }
    return Math.round(scale * 100) / 100;
  }

  /** Applies color mode to the app, recomputes the palette, publishes the snapshot, applies locale. */
  private apply(): void {
    if (this.applying) {
      return;
    }
    this.applying = true;
    try {
      this.applyColorMode();
      this.revision++;
      this.snapshotValue = ThemeManager.buildSnapshot(this.prefs, this.systemDark, this.revision);
      AppStorage.setOrCreate(THEME_STORAGE_KEY, this.snapshotValue);
      Strings.applyPreference(this.prefs.locale, this.systemLocaleTag);
    } finally {
      this.applying = false;
    }
  }

  private applyColorMode(): void {
    if (this.appContext === null) {
      return;
    }
    try {
      let mode: ConfigurationConstant.ColorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
      if (this.prefs.themeMode === 'light') {
        mode = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
      } else if (this.prefs.themeMode === 'dark') {
        mode = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      }
      if (mode === this.appliedColorMode) {
        // Already applied: setColorMode fires an environment callback, so
        // re-issuing the same mode loops apply() ↔ onSystemConfiguration forever.
        return;
      }
      this.appliedColorMode = mode;
      this.appContext.setColorMode(mode);
    } catch (err) {
      this.appliedColorMode = -1;
      // setColorMode unavailable: snapshot colors still reflect the mode
    }
  }

  /** Called from the ApplicationContext 'environment' callback. */
  onSystemConfiguration(config: Configuration): void {
    let changed: boolean = false;
    if (config.colorMode !== undefined) {
      const dark: boolean = config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      if (dark !== this.systemDark) {
        this.systemDark = dark;
        changed = this.prefs.themeMode === 'system';
      }
    }
    if (config.language !== undefined && config.language !== '' && config.language !== this.systemLocaleTag) {
      this.systemLocaleTag = config.language;
      changed = changed || this.prefs.locale === Strings.SYSTEM;
    }
    if (changed && this.initialized) {
      this.apply();
    }
  }

  // ---- Read API -----------------------------------------------------------

  snapshot(): ThemeSnapshot {
    return this.snapshotValue;
  }

  colors(): ThemeColors {
    return this.snapshotValue.colors;
  }

  isDark(): boolean {
    return this.snapshotValue.isDark;
  }

  prefsCopy(): ThemePrefs {
    const p: ThemePrefs = new ThemePrefs();
    p.themeMode = this.prefs.themeMode;
    p.pureBlack = this.prefs.pureBlack;
    p.primaryColor = this.prefs.primaryColor;
    p.primaryColors = this.prefs.primaryColors.slice();
    p.colorStyle = this.prefs.colorStyle;
    p.navigationBarStyle = this.prefs.navigationBarStyle;
    p.tabAnimation = this.prefs.tabAnimation;
    p.liquidGlass = this.prefs.liquidGlass;
    p.filledPrefixIcons = this.prefs.filledPrefixIcons;
    p.sidebarBlur = this.prefs.sidebarBlur;
    p.fontFamily = this.prefs.fontFamily;
    p.textScaleEnabled = this.prefs.textScaleEnabled;
    p.textScale = this.prefs.textScale;
    p.locale = this.prefs.locale;
    return p;
  }

  // ---- Write API (each persists + republishes) ----------------------------

  setThemeMode(mode: string): void {
    if (mode !== 'system' && mode !== 'light' && mode !== 'dark') {
      return;
    }
    this.prefs.themeMode = mode;
    this.commitPrefs();
  }

  setPureBlack(enabled: boolean): void {
    this.prefs.pureBlack = enabled;
    this.commitPrefs();
  }

  setPrimaryColor(hex: string): void {
    const norm: string = normalizeHexColor(hex);
    if (norm === '') {
      return;
    }
    this.prefs.primaryColor = norm;
    if (this.prefs.primaryColors.indexOf(norm) < 0) {
      this.prefs.primaryColors.push(norm);
    }
    this.commitPrefs();
  }

  addPrimaryColor(hex: string): void {
    this.setPrimaryColor(hex);
  }

  updatePrimaryColor(oldHex: string, newHex: string): void {
    const oldNorm: string = normalizeHexColor(oldHex);
    const newNorm: string = normalizeHexColor(newHex);
    if (newNorm === '' || oldNorm === '') {
      return;
    }
    const idx: number = this.prefs.primaryColors.indexOf(oldNorm);
    if (idx < 0 || oldNorm === newNorm) {
      return;
    }
    const dup: number = this.prefs.primaryColors.indexOf(newNorm);
    if (dup >= 0 && dup !== idx) {
      this.prefs.primaryColors.splice(idx, 1);
    } else {
      this.prefs.primaryColors[idx] = newNorm;
    }
    if (this.prefs.primaryColor === oldNorm) {
      this.prefs.primaryColor = newNorm;
    }
    this.commitPrefs();
  }

  removePrimaryColor(hex: string): void {
    const norm: string = normalizeHexColor(hex);
    const idx: number = this.prefs.primaryColors.indexOf(norm);
    if (idx < 0) {
      return;
    }
    this.prefs.primaryColors.splice(idx, 1);
    if (this.prefs.primaryColor === norm) {
      this.prefs.primaryColor = this.prefs.primaryColors.indexOf(DEFAULT_PRIMARY_COLOR) >= 0 || this.prefs.primaryColors.length === 0
        ? DEFAULT_PRIMARY_COLOR
        : this.prefs.primaryColors[0];
    }
    this.commitPrefs();
  }

  resetPrimaryColors(): void {
    this.prefs.primaryColors = DEFAULT_PRIMARY_COLORS.slice();
    this.prefs.primaryColor = DEFAULT_PRIMARY_COLOR;
    this.prefs.colorStyle = 'vivid';
    this.commitPrefs();
  }

  setColorStyle(style: string): void {
    if (style !== 'vivid' && style !== 'tinted' && style !== 'soft' && style !== 'monochrome') {
      return;
    }
    this.prefs.colorStyle = style;
    this.commitPrefs();
  }

  setNavigationBarStyle(style: string): void {
    if (style !== 'floating' && style !== 'docked') {
      return;
    }
    this.prefs.navigationBarStyle = style;
    this.commitPrefs();
  }

  setTabAnimation(anim: string): void {
    if (anim !== 'slide' && anim !== 'fade') {
      return;
    }
    this.prefs.tabAnimation = anim;
    this.commitPrefs();
  }

  setLiquidGlass(mode: string): void {
    if (mode !== 'none' && mode !== 'standard' && mode !== 'ultra') {
      return;
    }
    this.prefs.liquidGlass = mode;
    this.commitPrefs();
  }

  setFilledPrefixIcons(enabled: boolean): void {
    this.prefs.filledPrefixIcons = enabled;
    this.commitPrefs();
  }

  setSidebarBlur(enabled: boolean): void {
    this.prefs.sidebarBlur = enabled;
    this.commitPrefs();
  }

  setFontFamily(family: string): void {
    this.prefs.fontFamily = family.trim();
    this.commitPrefs();
  }

  setTextScaleEnabled(enabled: boolean): void {
    this.prefs.textScaleEnabled = enabled;
    this.commitPrefs();
  }

  setTextScale(scale: number): void {
    this.prefs.textScale = ThemeManager.clampScale(scale);
    this.commitPrefs();
  }

  /** Sets the language preference: 'system' or a locale code ('en' .. 'zh'). */
  setLocale(pref: string): void {
    this.prefs.locale = Strings.normalizePreference(pref);
    this.commitPrefs();
  }
}
