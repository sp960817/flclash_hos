/**
 * Tiny navigation helper for WS9 tools pages (ToolsView rows, About →
 * Check update, Check update → release page, etc.).
 *
 * The shell owns the sub-page stack (Shell.push is private), so the
 * integration can either pass `onOpen` through ToolsViewParams or plug a
 * handler here once:
 *
 *   ToolsNav.setHandler((route) => shell.push(route));
 *
 * Without a handler `open()` still reports whether the route exists in
 * SubPageRegistry so callers can fall back to inline behaviour.
 */
import { SubPageRegistry } from '../../services/SubPageRegistry';

export class ToolsNav {
  private static handler: ((route: string) => void) | null = null;

  static setHandler(handler: ((route: string) => void) | null): void {
    ToolsNav.handler = handler;
  }

  /** True when the route id is registered (built-in or by any workstream). */
  static canOpen(route: string): boolean {
    return SubPageRegistry.get().has(route);
  }

  /** First registered route id among `routes`, or '' when none is registered. */
  static resolve(routes: string[]): string {
    for (let i = 0; i < routes.length; i++) {
      if (SubPageRegistry.get().has(routes[i])) {
        return routes[i];
      }
    }
    return '';
  }

  /**
   * Pushes the route through the shell handler. Returns false when the route
   * is unknown or no handler is installed (then nothing happened).
   */
  static open(route: string): boolean {
    if (!SubPageRegistry.get().has(route)) {
      return false;
    }
    if (ToolsNav.handler === null) {
      return false;
    }
    ToolsNav.handler(route);
    return true;
  }
}
