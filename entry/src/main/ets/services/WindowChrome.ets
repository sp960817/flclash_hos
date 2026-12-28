/**
 * Edge-to-edge window chrome for HarmonyOS.
 *
 * The page keeps its normal safe layout so ArkUI continues to place content
 * below the status bar and above the gesture indicator. The shell background
 * expands into those areas, while both system bars are transparent, making
 * the top header and the floating bottom dock feel continuous with the page.
 */
import { window } from '@kit.ArkUI';

const LIGHT_CONTENT: string = '#FF1F1A1A';
const DARK_CONTENT: string = '#FFFFFFFF';
const TRANSPARENT: string = '#00000000';

/**
 * Switches the window to immersive layout so page content and the transparent
 * shell background continue all the way to the physical bottom edge. Callers
 * compensate the status-bar area with the live top avoid-area inset.
 */
export function enableImmersiveWindow(win: window.Window): Promise<void> {
  return win.setWindowLayoutFullScreen(true).catch(() => {
    // Preview / non-phone windows may not support immersive layout.
  });
}

/** Applies transparent system bars and readable system icon colours. */
export function applyWindowChrome(win: window.Window, isDark: boolean): void {
  const contentColor: string = isDark ? DARK_CONTENT : LIGHT_CONTENT;
  // Remove the platform's fixed light/dark window backdrop so the expanded
  // ArkUI background (and the gesture-bar area) follows the theme instead of
  // showing a separate solid strip below the home indicator.
  try {
    win.setWindowBackgroundColor(TRANSPARENT);
  } catch (err) {
    // Keep the default backdrop on windows that do not allow transparency.
  }
  win.setWindowSystemBarProperties({
    statusBarColor: TRANSPARENT,
    navigationBarColor: TRANSPARENT,
    statusBarContentColor: contentColor,
    navigationBarContentColor: contentColor
  }).catch(() => {
    // Some preview and non-phone windows do not expose system bars.
  });
}
