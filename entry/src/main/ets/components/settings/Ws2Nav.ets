/**
 * In-page navigation for the WS2 settings pages (nested sub-pages).
 *
 * The shell (components/Shell.ets, WS1) owns the top-level sub-page stack and
 * exposes no public "push" API to pages, so WS2 hosts its own nested stack:
 *
 *   - `Ws2Bodies` is WS2's table of direct page bodies (route id → title key +
 *     builder). `register.ets` fills it and registers, in SubPageRegistry, the
 *     shared `ws2HostBuilder` for every WS2 route.
 *   - `Ws2PageHost` is what `ws2HostBuilder` mounts: it renders the root page
 *     and, when a page calls `Ws2Nav.open('port')`, pushes the route on a
 *     local stack with a back header + title (same look as the Shell bar).
 *   - SettingsView registers the same Ws2Nav handler itself, so links from the
 *     settings list and from GeneralPage/TunPage share one nested stack.
 *
 * Route bodies resolve from Ws2Bodies first, then from SubPageRegistry, so
 * WS1 pages ('theme', 'language') can be pushed from WS2 pages too.
 */
import { SubPageArg, SubPageBuilder, SubPageEntry, SubPageRegistry } from '../../services/SubPageRegistry';
import { Strings } from '../../services/Strings';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Glyph } from '../common/Glyph';

export class Ws2Nav {
  private static handler: ((route: string, param: string) => void) | null = null;

  static set(handler: ((route: string, param: string) => void) | null): void {
    Ws2Nav.handler = handler;
  }

  /** Pushes a route on the active nested stack. False when no host is mounted. */
  static open(route: string, param: string = ''): boolean {
    if (Ws2Nav.handler === null) {
      return false;
    }
    if (Ws2Bodies.get(route) === null && !SubPageRegistry.get().has(route)) {
      return false;
    }
    Ws2Nav.handler(route, param);
    return true;
  }

  static canOpen(route: string): boolean {
    return Ws2Nav.handler !== null && (Ws2Bodies.get(route) !== null || SubPageRegistry.get().has(route));
  }
}

class Ws2Body {
  titleKey: string = '';
  builder: SubPageBuilder;

  constructor(titleKey: string, builder: SubPageBuilder) {
    this.titleKey = titleKey;
    this.builder = builder;
  }
}

/** WS2's own route bodies (direct pages, not the host wrapper). */
export class Ws2Bodies {
  private static entries: Map<string, Ws2Body> = new Map<string, Ws2Body>();

  static register(id: string, titleKey: string, builder: SubPageBuilder): void {
    Ws2Bodies.entries.set(id, new Ws2Body(titleKey, builder));
  }

  static get(id: string): Ws2Body | null {
    const e: Ws2Body | undefined = Ws2Bodies.entries.get(id);
    return e !== undefined ? e : null;
  }

  static has(id: string): boolean {
    return Ws2Bodies.entries.has(id);
  }

  static titleKey(id: string): string {
    const e: Ws2Body | null = Ws2Bodies.get(id);
    return e !== null ? e.titleKey : '';
  }
}

/** Title of a nested route (WS2 bodies first, then SubPageRegistry). */
export function ws2RouteTitle(route: string): string {
  const k: string = Ws2Bodies.titleKey(route);
  if (k !== '') {
    return Strings.t(k);
  }
  const e: SubPageEntry | null = SubPageRegistry.get().get(route);
  return e !== null ? Strings.t(e.titleKey) : route;
}

/** Back header + body for one nested route (same look as the Shell sub-page bar). */
@Component
export struct Ws2NestedFrame {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop route: string = '';
  @Prop param: string = '';
  onBack: () => void = () => {
  };

  private bodyBuilder(): SubPageBuilder | null {
    const own: Ws2Body | null = Ws2Bodies.get(this.route);
    if (own !== null) {
      return own.builder;
    }
    const e: SubPageEntry | null = SubPageRegistry.get().get(this.route);
    return e !== null ? e.builder : null;
  }

  build() {
    Column() {
      Row({ space: 4 }) {
        Row() {
          Glyph({ icon: $r('app.media.ic_arrow_back'), iconSize: 24, tint: this.theme.colors.onSurface })
        }
        .width(44)
        .height(44)
        .justifyContent(FlexAlign.Center)
        .borderRadius(22)
        .onClick(() => {
          this.onBack();
        })

        Text(ws2RouteTitle(this.route))
          .fontSize(this.theme.scaled(17))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding({ left: 6, right: 16, top: 2, bottom: 2 })
      .alignItems(VerticalAlign.Center)

      Stack() {
        if (this.bodyBuilder() !== null) {
          this.body(this.bodyBuilder() as SubPageBuilder)
        }
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }

  @Builder
  body(b: SubPageBuilder) {
    b.builder(new SubPageArg(this.route, this.param))
  }
}

/**
 * Host for one top-level WS2 route: local nested stack, Ws2Nav handler bound
 * while mounted. Mounted by `ws2HostBuilder` (components/settings/register.ets).
 */
@Component
export struct Ws2PageHost {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop rootRoute: string = '';
  @Prop param: string = '';
  @State stack: string[] = [];
  @State params: string[] = [];

  aboutToAppear(): void {
    this.stack = [this.rootRoute];
    this.params = [this.param];
    Ws2Nav.set((route: string, param: string) => {
      this.push(route, param);
    });
  }

  aboutToDisappear(): void {
    Ws2Nav.set(null);
  }

  private push(route: string, param: string): void {
    const next: string[] = this.stack.slice();
    next.push(route);
    const nextParams: string[] = this.params.slice();
    nextParams.push(param);
    this.stack = next;
    this.params = nextParams;
  }

  private pop(): void {
    if (this.stack.length <= 1) {
      return;
    }
    this.stack = this.stack.slice(0, this.stack.length - 1);
    this.params = this.params.slice(0, this.params.length - 1);
  }

  private topRoute(): string {
    return this.stack.length > 0 ? this.stack[this.stack.length - 1] : this.rootRoute;
  }

  private topParam(): string {
    return this.params.length > 0 ? this.params[this.params.length - 1] : '';
  }

  private rootBuilder(): SubPageBuilder | null {
    const own: Ws2Body | null = Ws2Bodies.get(this.rootRoute);
    return own !== null ? own.builder : null;
  }

  @Builder
  rootBody(b: SubPageBuilder) {
    b.builder(new SubPageArg(this.rootRoute, this.topParam()))
  }

  build() {
    Column() {
      if (this.stack.length > 1) {
        Ws2NestedFrame({
          route: this.topRoute(),
          param: this.topParam(),
          onBack: () => {
            this.pop();
          }
        })
      } else {
        Stack() {
          if (this.rootBuilder() !== null) {
            this.rootBody(this.rootBuilder() as SubPageBuilder)
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
