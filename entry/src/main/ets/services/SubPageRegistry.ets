/**
 * Sub-page registry for the app shell.
 *
 * The shell (components/Shell.ets) pushes sub-pages as full screens with a
 * back button. A sub-page is a global @Builder function wrapped with
 * `wrapBuilder(...)` plus a localized title key (services/Strings.ets K.*) and
 * an optional icon. Later workstreams register their pages like this
 * (typically from pages/SubPages.ets):
 *
 *   @Builder
 *   function generalPageBuilder(arg: SubPageArg) {
 *     GeneralPage()
 *   }
 *   ...
 *   SubPageRegistry.get().registerRoute('general', K.general,
 *       wrapBuilder(generalPageBuilder), $r('app.media.ic_settings'));
 *
 * Re-registering the same id replaces the entry (idempotent for hot reloads).
 * Built-in routes are registered by components/SubPageBuilders.ets.
 */

/** Argument passed to every sub-page builder. `param` carries a route-specific string. */
export class SubPageArg {
  route: string = '';
  param: string = '';

  constructor(route: string, param: string) {
    this.route = route;
    this.param = param;
  }
}

export type SubPageBuilder = WrappedBuilder<[SubPageArg]>;

export class SubPageEntry {
  id: string = '';
  titleKey: string = '';
  builder: SubPageBuilder | null = null;
  icon: Resource | null = null;

  constructor(id: string, titleKey: string, builder: SubPageBuilder | null, icon: Resource | null) {
    this.id = id;
    this.titleKey = titleKey;
    this.builder = builder;
    this.icon = icon;
  }
}

export class SubPageRegistry {
  private static instance: SubPageRegistry | null = null;

  static get(): SubPageRegistry {
    if (SubPageRegistry.instance === null) {
      SubPageRegistry.instance = new SubPageRegistry();
    }
    return SubPageRegistry.instance;
  }

  private entries: Map<string, SubPageEntry> = new Map<string, SubPageEntry>();
  private order: string[] = [];

  /** Registers (or replaces) a route. `builder` may be null for a placeholder page. */
  registerRoute(id: string, titleKey: string, builder: SubPageBuilder | null, icon: Resource | null): void {
    if (id === '') {
      return;
    }
    const entry: SubPageEntry = new SubPageEntry(id, titleKey, builder, icon);
    this.entries.set(id, entry);
    if (this.order.indexOf(id) < 0) {
      this.order.push(id);
    }
  }

  /** Registers an entry object. */
  register(entry: SubPageEntry): void {
    this.registerRoute(entry.id, entry.titleKey, entry.builder, entry.icon);
  }

  get(id: string): SubPageEntry | null {
    const entry: SubPageEntry | undefined = this.entries.get(id);
    return entry !== undefined ? entry : null;
  }

  has(id: string): boolean {
    return this.entries.has(id);
  }

  /** Route ids in registration order. */
  ids(): string[] {
    return this.order.slice();
  }

  /** Entries in registration order. */
  list(): SubPageEntry[] {
    const out: SubPageEntry[] = [];
    for (let i = 0; i < this.order.length; i++) {
      const entry: SubPageEntry | undefined = this.entries.get(this.order[i]);
      if (entry !== undefined) {
        out.push(entry);
      }
    }
    return out;
  }

  clear(): void {
    this.entries.clear();
    this.order = [];
  }
}
