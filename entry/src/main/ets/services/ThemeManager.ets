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
 * and re-render whenever a setter runs or the system dark/light mode flips.
 *
 * Dark mode is applied for real: `ApplicationContext.setColorMode` switches the
 * app's resource qualifier, so `$r('app.color.*')` (light + resources/dark
 * override) follows `themeMode` (system/light/dark). Seed color + colorStyle
 * drive the computed `ThemeColors` palette (OKLCH-style tonal palette, an
 * approximation of FlClash's Material color-utilities scheme) used by
 * components/common/*. Legacy views that still use $r('app.color.*') keep the
 * static seed (#F44847) until they are rewritten on top of the kit.
 *
 * Honest notes on cosmetic-only FlClash knobs:
 *  - liquidGlass (none/standard/ultra), sidebarBlur: desktop-only in FlClash;
 *    stored and exposed, no runtime effect on HarmonyOS.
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
  colorStyle: string = 'vivid'; // vivid | soft | monochrome
  navigationBarStyle: string = 'floating'; // floating | docked
  tabAnimation: string = 'fade'; // slide | fade (FlClash default: fade)
  liquidGlass: string = 'none'; // none | standard | ultra (stored only)
  filledPrefixIcons: boolean = false;
  sidebarBlur: boolean = false; // stored only
  fontFamily: string = '';
  textScaleEnabled: boolean = false;
  textScale: number = 1.0;
  locale: string = 'system'; // system | en | es | fr | ja | ko | ru | zh
}

export class ThemeColors {
  isDark: boolean = false;
  background: string = '#F5F6F8';
  onBackground: string = '#141C24';
  surface: string = '#FFFFFF';
  onSurface: string = '#141C24';
  surfaceContainer: string = '#EEF0F4';
  surfaceContainerHigh: string = '#E4E8EE';
  onSurfaceVariant: string = '#5B6673';
  outline: string = '#8A9099';
  outlineVariant: string = '#D5D9DE';
  primary: string = '#F44847';
  onPrimary: string = '#FFFFFF';
  primaryContainer: string = '#FFDAD8';
  onPrimaryContainer: string = '#410004';
  error: string = '#BA1A1A';
  onError: string = '#FFFFFF';
  success: string = '#107647';
  warning: string = '#A65B00';
  scrim: string = '#99000000';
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

/**
 * One tone of a tonal palette: OKLab lightness = tone/100, chroma = seed chroma
 * * chromaFactor, gamut-clamped by reducing chroma until it fits sRGB.
 */
function toneColor(seed: Lab, tone: number, chromaFactor: number): string {
  const chroma: number = Math.sqrt(seed.a * seed.a + seed.b * seed.b) * chromaFactor;
  const hue: number = Math.atan2(seed.b, seed.a);
  const lightness: number = tone / 100;
  const tryLab: Lab = new Lab();
  const out: Rgb = new Rgb();
  let c: number = chroma;
  for (let i = 0; i < 24; i++) {
    tryLab.l = lightness;
    tryLab.a = Math.cos(hue) * c;
    tryLab.b = Math.sin(hue) * c;
    if (oklabToLinear(tryLab, out)) {
      out.r = linearToSrgb(clamp01(out.r));
      out.g = linearToSrgb(clamp01(out.g));
      out.b = linearToSrgb(clamp01(out.b));
      return rgbToHex(out);
    }
    c = c * 0.85;
  }
  const gray: Rgb = new Rgb();
  gray.r = linearToSrgb(clamp01(lightness * lightness));
  gray.g = gray.r;
  gray.b = gray.r;
  return rgbToHex(gray);
}

function chromaFactorOf(colorStyle: string): number {
  if (colorStyle === 'soft') {
    return 0.5;
  }
  if (colorStyle === 'monochrome') {
    return 0.0;
  }
  return 1.0;
}

/** Builds the resolved color set for a seed / dark / pureBlack / colorStyle combination. */
export function buildThemeColors(seedHex: string, isDark: boolean, pureBlack: boolean, colorStyle: string): ThemeColors {
  const c: ThemeColors = new ThemeColors();
  const seedNorm: string = normalizeHexColor(seedHex);
  const seed: Lab = rgbToOklab(hexToRgb(seedNorm === '' ? DEFAULT_PRIMARY_COLOR : seedNorm));
  const cf: number = chromaFactorOf(colorStyle);
  const neutral: number = cf < 0.14 ? cf : 0.14;
  c.isDark = isDark;
  c.primary = toneColor(seed, isDark ? 80 : 40, cf);
  c.onPrimary = toneColor(seed, isDark ? 20 : 100, cf * 0.3);
  c.primaryContainer = toneColor(seed, isDark ? 30 : 90, cf);
  c.onPrimaryContainer = toneColor(seed, isDark ? 90 : 10, cf * 0.6);
  if (isDark) {
    c.background = pureBlack ? '#000000' : toneColor(seed, 6, neutral);
    c.surface = pureBlack ? '#000000' : toneColor(seed, 8, neutral);
    c.surfaceContainer = pureBlack ? '#121212' : toneColor(seed, 13, neutral);
    c.surfaceContainerHigh = pureBlack ? '#1D1D1D' : toneColor(seed, 18, neutral);
    c.onBackground = toneColor(seed, 92, neutral);
    c.onSurface = toneColor(seed, 92, neutral);
    c.onSurfaceVariant = toneColor(seed, 78, neutral);
    c.outline = toneColor(seed, 60, neutral);
    c.outlineVariant = toneColor(seed, 28, neutral);
    c.error = '#FFB4A8';
    c.onError = '#690005';
    c.success = '#6DD58C';
    c.warning = '#FFB86B';
    c.scrim = '#B3000000';
  } else {
    c.background = toneColor(seed, 97, neutral);
    c.surface = toneColor(seed, 99, neutral);
    c.surfaceContainer = toneColor(seed, 94, neutral);
    c.surfaceContainerHigh = toneColor(seed, 90, neutral);
    c.onBackground = toneColor(seed, 12, neutral);
    c.onSurface = toneColor(seed, 12, neutral);
    c.onSurfaceVariant = toneColor(seed, 42, neutral);
    c.outline = toneColor(seed, 55, neutral);
    c.outlineVariant = toneColor(seed, 84, neutral);
    c.error = '#BA1A1A';
    c.onError = '#FFFFFF';
    c.success = '#107647';
    c.warning = '#A65B00';
    c.scrim = '#99000000';
  }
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
    p.colorStyle = style === 'vivid' || style === 'soft' || style === 'monochrome' ? style : 'vivid';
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
    p.locale = store.getString('locale', Strings.SYSTEM);
    this.prefs = p;
  }

  private savePrefs(): void {
    const store: SettingsStore = SettingsStore.get();
    if (!store.isReady()) {
      return;
    }
    store.setString('theme.mode', this.prefs.themeMode);
    store.setBoolean('theme.pureBlack', this.prefs.pureBlack);
    store.setString('theme.primaryColor', this.prefs.primaryColor);
    store.setString('theme.primaryColors', JSON.stringify(this.prefs.primaryColors));
    store.setString('theme.colorStyle', this.prefs.colorStyle);
    store.setString('theme.navigationBarStyle', this.prefs.navigationBarStyle);
    store.setString('theme.tabAnimation', this.prefs.tabAnimation);
    store.setString('theme.liquidGlass', this.prefs.liquidGlass);
    store.setBoolean('theme.filledPrefixIcons', this.prefs.filledPrefixIcons);
    store.setBoolean('theme.sidebarBlur', this.prefs.sidebarBlur);
    store.setString('theme.fontFamily', this.prefs.fontFamily);
    store.setBoolean('theme.textScaleEnabled', this.prefs.textScaleEnabled);
    store.setNumber('theme.textScale', this.prefs.textScale);
    store.setString('locale', this.prefs.locale);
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
        changed = true;
      }
    }
    if (config.language !== undefined && config.language !== '' && config.language !== this.systemLocaleTag) {
      this.systemLocaleTag = config.language;
      changed = true;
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
    this.savePrefs();
    this.apply();
  }

  setPureBlack(enabled: boolean): void {
    this.prefs.pureBlack = enabled;
    this.savePrefs();
    this.apply();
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
    this.savePrefs();
    this.apply();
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
    this.savePrefs();
    this.apply();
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
    this.savePrefs();
    this.apply();
  }

  resetPrimaryColors(): void {
    this.prefs.primaryColors = DEFAULT_PRIMARY_COLORS.slice();
    this.prefs.primaryColor = DEFAULT_PRIMARY_COLOR;
    this.prefs.colorStyle = 'vivid';
    this.savePrefs();
    this.apply();
  }

  setColorStyle(style: string): void {
    if (style !== 'vivid' && style !== 'soft' && style !== 'monochrome') {
      return;
    }
    this.prefs.colorStyle = style;
    this.savePrefs();
    this.apply();
  }

  setNavigationBarStyle(style: string): void {
    if (style !== 'floating' && style !== 'docked') {
      return;
    }
    this.prefs.navigationBarStyle = style;
    this.savePrefs();
    this.apply();
  }

  setTabAnimation(anim: string): void {
    if (anim !== 'slide' && anim !== 'fade') {
      return;
    }
    this.prefs.tabAnimation = anim;
    this.savePrefs();
    this.apply();
  }

  setLiquidGlass(mode: string): void {
    if (mode !== 'none' && mode !== 'standard' && mode !== 'ultra') {
      return;
    }
    this.prefs.liquidGlass = mode;
    this.savePrefs();
    this.apply();
  }

  setFilledPrefixIcons(enabled: boolean): void {
    this.prefs.filledPrefixIcons = enabled;
    this.savePrefs();
    this.apply();
  }

  setSidebarBlur(enabled: boolean): void {
    this.prefs.sidebarBlur = enabled;
    this.savePrefs();
    this.apply();
  }

  setFontFamily(family: string): void {
    this.prefs.fontFamily = family.trim();
    this.savePrefs();
    this.apply();
  }

  setTextScaleEnabled(enabled: boolean): void {
    this.prefs.textScaleEnabled = enabled;
    this.savePrefs();
    this.apply();
  }

  setTextScale(scale: number): void {
    this.prefs.textScale = ThemeManager.clampScale(scale);
    this.savePrefs();
    this.apply();
  }

  /** Sets the language preference: 'system' or a locale code ('en' .. 'zh'). */
  setLocale(pref: string): void {
    this.prefs.locale = Strings.normalizePreference(pref);
    this.savePrefs();
    this.apply();
  }
}
