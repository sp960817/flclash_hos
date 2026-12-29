/**
 * Dashboard visual tokens — FlClash v0.9.7 views/dashboard/style.dart.
 *
 * Surface levels (page -> card -> block -> inset), the data-series tint, the
 * status fills and the dashboard corner radii, derived from the active
 * ThemeSnapshot so light / dark / pureBlack and the picked seed colour all
 * follow the app palette. Kept as pure functions so every dashboard card
 * shares one definition.
 *
 * Roles map straight onto the ThemeColors surface ladder (the palette already
 * handles light/dark brightness inversion):
 *   page = background, card = surface, tone = surfaceContainer,
 *   tone2 = surfaceContainerHigh.
 *
 * Mirrors `DashboardColors.of` / `DashboardCorner` / `DashboardShadows`.
 */
import { ThemeSnapshot } from '../../services/ThemeManager';
import {
  WIDGET_CONFIG_WARNINGS,
  WIDGET_CONNECTION_STATS,
  WIDGET_CURRENT_OUTBOUND,
  WIDGET_INTRANET_IP,
  WIDGET_MEMORY_INFO,
  WIDGET_MITM_STATUS,
  WIDGET_NETWORK_SPEED,
  WIDGET_OUTBOUND_MODE,
  WIDGET_PROFILES,
  WIDGET_PROXY_GROUPS,
  WIDGET_SERVICE_STATUS,
  WIDGET_TAILNET_STATUS,
  WIDGET_USAGE_TODAY
} from '../../services/models/DashboardModels';

/** DashboardCorner: off the AppCorner scale, a dashboard card is taller. */
export const DASH_CARD_RADIUS: number = 26;
export const DASH_BLOCK_RADIUS: number = 16;
export const DASH_TAB_RADIUS: number = 16;
export const DASH_BADGE_RADIUS: number = 14;

function hex2(v: number): string {
  const clamped: number = v < 0 ? 0 : (v > 255 ? 255 : Math.round(v));
  const s: string = clamped.toString(16).toUpperCase();
  return s.length < 2 ? '0' + s : s;
}

function rgbOf(hex: string): number[] {
  let s: string = hex.trim();
  if (s.indexOf('#') === 0) {
    s = s.substring(1);
  }
  if (s.length === 8) {
    s = s.substring(2);
  }
  const r: number = parseInt(s.substring(0, 2), 16);
  const g: number = parseInt(s.substring(2, 4), 16);
  const b: number = parseInt(s.substring(4, 6), 16);
  const out: number[] = [];
  out.push(Number.isNaN(r) ? 0 : r);
  out.push(Number.isNaN(g) ? 0 : g);
  out.push(Number.isNaN(b) ? 0 : b);
  return out;
}

/** Color.alphaBlend(fg @ alpha, bg) as '#RRGGBB'. */
export function dashBlend(fg: string, bg: string, alpha: number): string {
  const f: number[] = rgbOf(fg);
  const b: number[] = rgbOf(bg);
  const a: number = alpha < 0 ? 0 : (alpha > 1 ? 1 : alpha);
  return '#' + hex2(f[0] * a + b[0] * (1 - a)) + hex2(f[1] * a + b[1] * (1 - a))
    + hex2(f[2] * a + b[2] * (1 - a));
}

/** '#RRGGBB' + alpha 0..1 -> '#AARRGGBB' (ArkUI ARGB string). */
export function dashAlpha(hex: string, alpha: number): string {
  const a: number = alpha < 0 ? 0 : (alpha > 1 ? 1 : alpha);
  const av: string = hex2(a * 255);
  const c: number[] = rgbOf(hex);
  return '#' + av + hex2(c[0]) + hex2(c[1]) + hex2(c[2]);
}

/** Readable text colour on a solid fill (dark on light fills, white on dark). */
export function dashOnColor(hex: string): string {
  const c: number[] = rgbOf(hex);
  const luma: number = (0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2]) / 255;
  return luma > 0.6 ? '#101418' : '#FFFFFF';
}

/** DashboardColors.page — scaffold body (ui-shell role: background). */
export function dashPage(theme: ThemeSnapshot): string {
  return theme.colors.background;
}

/** DashboardColors.card — cards / grouped runs (ui-shell role: surface). */
export function dashCard(theme: ThemeSnapshot): string {
  return theme.colors.surface;
}

/** DashboardColors.tone — blocks inside a card (ui-shell role: surfaceContainer). */
export function dashTone(theme: ThemeSnapshot): string {
  return theme.colors.surfaceContainer;
}

/** DashboardColors.tone2 — inset wells inside a block (ui-shell: surfaceContainerHigh). */
export function dashTone2(theme: ThemeSnapshot): string {
  return theme.colors.surfaceContainerHigh;
}

/** DashboardColors.series2 — primary at 45% over the card. */
export function dashSeries2(theme: ThemeSnapshot): string {
  return dashBlend(theme.colors.primary, dashCard(theme), 0.45);
}

/** Solid status fill for a chip / badge (DashboardChipTone ok|warn|error). */
export function dashStatusFill(theme: ThemeSnapshot, kind: string): string {
  if (kind === 'ok') {
    return theme.colors.success;
  }
  if (kind === 'warn') {
    return theme.colors.warning;
  }
  if (kind === 'error') {
    return theme.colors.error;
  }
  return dashTone(theme);
}

/** Foreground paired with dashStatusFill (onSuccessFill / onWarningFill / ...). */
export function dashStatusOn(theme: ThemeSnapshot, kind: string): string {
  if (kind === 'ok' || kind === 'warn' || kind === 'error') {
    return dashOnColor(dashStatusFill(theme, kind));
  }
  return theme.colors.onSurfaceVariant;
}

/** DashboardShadows.e1 (card resting shadow). */
export function dashCardShadow(theme: ThemeSnapshot): string {
  return theme.isDark ? '#33000000' : '#0D000000';
}

/** Companion icon for each dashboard widget (edit rows, slot sheet). */
export function dashWidgetGlyph(id: string): Resource {
  if (id === WIDGET_NETWORK_SPEED) {
    return $r('app.media.ic_requests');
  }
  if (id === WIDGET_OUTBOUND_MODE) {
    return $r('app.media.ic_tab_proxies');
  }
  if (id === WIDGET_PROFILES) {
    return $r('app.media.ic_tab_profiles');
  }
  if (id === WIDGET_PROXY_GROUPS) {
    return $r('app.media.ic_resources');
  }
  if (id === WIDGET_CONNECTION_STATS) {
    return $r('app.media.ic_logs');
  }
  if (id === WIDGET_INTRANET_IP) {
    return $r('app.media.ic_tools_access');
  }
  if (id === WIDGET_MEMORY_INFO) {
    return $r('app.media.ic_tools_ntp');
  }
  if (id === WIDGET_USAGE_TODAY) {
    return $r('app.media.ic_usage');
  }
  if (id === WIDGET_SERVICE_STATUS) {
    return $r('app.media.ic_tools_dns');
  }
  if (id === WIDGET_CONFIG_WARNINGS) {
    return $r('app.media.ic_tools_disclaimer');
  }
  if (id === WIDGET_TAILNET_STATUS) {
    return $r('app.media.ic_tools_tailscale');
  }
  if (id === WIDGET_MITM_STATUS) {
    return $r('app.media.ic_tools_mitm');
  }
  if (id === WIDGET_CURRENT_OUTBOUND) {
    return $r('app.media.ic_tab_dashboard');
  }
  return $r('app.media.ic_tab_dashboard');
}

/** Normalize once per series. A changed peak also rescales unchanged samples. */
export function dashBarHeights(values: number[], height: number, minimum: number): number[] {
  let peak: number = 1;
  for (const value of values) {
    peak = Math.max(peak, value);
  }
  return values.map((value: number) => Math.max(minimum, value / peak * height));
}
