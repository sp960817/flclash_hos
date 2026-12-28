/**
 * Sub-page route manifest (created by WS0; APPEND-ONLY).
 *
 * The main page (pages/Index.ets, WS1) renders sub-pages pushed onto its
 * navigation stack by looking them up here. Every later workstream delivers
 * its sub-page as a component and the integration thread appends ONE entry at
 * the END of `SUB_PAGES` — never edit or reorder existing entries, so merges
 * do not conflict on adjacent lines.
 *
 * Example entry (filled by integration once the component exists):
 *
 *     {
 *       key: 'settings.general',
 *       title: '常规设置',
 *       builder: () => { GeneralSettingsPage() }
 *     }
 *
 * `builder` is an ArkUI builder closure (`@Builder`-style `() => void`); the
 * host page renders it inside its stack container:
 *
 *     ForEach(SUB_PAGES, (route: SubPageRoute) => { ... }, (route: SubPageRoute) => route.key)
 *     if (activeRoute !== '') { findSubPage(activeRoute).builder() }
 */

export interface SubPageRoute {
  /** Stable route key, e.g. 'settings.general', 'requests.dns', 'tools.mitm'. */
  key: string;
  /** Navigation-bar title shown while the sub-page is open. */
  title: string;
  /** Renders the sub-page body (ArkUI builder closure). */
  builder: () => void;
  /** Optional breadcrumb parent key ('tools', 'settings', ...). */
  parent?: string;
}

/** Append-only route table. Integration appends entries at the end. */
export const SUB_PAGES: SubPageRoute[] = [];

/** Looks up a registered sub-page by key; null when unknown. */
export function findSubPage(key: string): SubPageRoute | null {
  for (const route of SUB_PAGES) {
    if (route.key === key) {
      return route;
    }
  }
  return null;
}
