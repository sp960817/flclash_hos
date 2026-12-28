/**
 * RouteHost — renders a SubPageRegistry route embedded inside another view
 * (the Profiles tab has no access to Shell.push, which is private to the shell).
 *
 * It mirrors Shell.subPage(): back header + title (Strings.t(titleKey)) + the
 * route's registered WrappedBuilder<[SubPageArg]>, or an honest "coming soon"
 * EmptyState when the route is missing / has no builder yet (e.g. a WS3b page
 * that has not merged).
 *
 * ProfileNav is the tiny channel the Profiles tab installs so nested pages can
 * open another route (preview / edit / extend / resources) in the tab overlay.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { SubPageArg, SubPageEntry, SubPageRegistry } from '../../services/SubPageRegistry';
import { Glyph } from '../common/Glyph';
import { EmptyState } from '../common/EmptyState';

export class ProfileNav {
  private static handler: ((route: string, param: string) => void) | null = null;

  static setHandler(handler: ((route: string, param: string) => void) | null): void {
    ProfileNav.handler = handler;
  }

  static clearHandler(handler: ((route: string, param: string) => void) | null): void {
    if (ProfileNav.handler === handler) {
      ProfileNav.handler = null;
    }
  }

  /** Opens a route in the Profiles tab overlay when installed. */
  static open(route: string, param: string = ''): boolean {
    if (ProfileNav.handler === null) {
      return false;
    }
    ProfileNav.handler(route, param);
    return true;
  }
}

/** True when a route is registered with a real builder (not a placeholder). */
export function routeAvailable(id: string): boolean {
  const entry: SubPageEntry | null = SubPageRegistry.get().get(id);
  return entry !== null && entry.builder !== null;
}

/**
 * Back handlers of the currently mounted embedded RouteHosts (innermost last).
 * The shell's back (system gesture via ShellBack.dispatch and the editor /
 * rule_form / filter_form save + cancel buttons) closes the innermost embedded
 * sub-route before it would pop the shell's own sub-page stack.
 */
export class RouteBack {
  private static handlers: (() => void)[] = [];

  static push(handler: () => void): void {
    const idx: number = RouteBack.handlers.indexOf(handler);
    if (idx >= 0) {
      RouteBack.handlers.splice(idx, 1);
    }
    RouteBack.handlers.push(handler);
  }

  static remove(handler: () => void): void {
    const idx: number = RouteBack.handlers.indexOf(handler);
    if (idx >= 0) {
      RouteBack.handlers.splice(idx, 1);
    }
  }

  /** Closes the innermost embedded route; false when none is open. */
  static dispatch(): boolean {
    const n: number = RouteBack.handlers.length;
    if (n === 0) {
      return false;
    }
    RouteBack.handlers[n - 1]();
    return true;
  }
}

@Component
export struct RouteHost {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop route: string = '';
  @Prop param: string = '';
  onBack: () => void = () => {
  };
  private backHandler: () => void = () => {
    this.onBack();
  };

  aboutToAppear(): void {
    RouteBack.push(this.backHandler);
  }

  aboutToDisappear(): void {
    RouteBack.remove(this.backHandler);
  }

  private entry(): SubPageEntry | null {
    return SubPageRegistry.get().get(this.route);
  }

  private title(): string {
    const e: SubPageEntry | null = this.entry();
    if (e === null) {
      return this.route;
    }
    return Strings.t(e.titleKey);
  }

  @Builder
  bodyOf(entry: SubPageEntry) {
    if (entry.builder !== null) {
      entry.builder.builder(new SubPageArg(this.route, this.param))
    } else {
      EmptyState({
        title: Strings.t(entry.titleKey),
        description: Strings.t(K.serviceComingSoon)
      })
    }
  }

  @Builder
  missing() {
    EmptyState({
      title: this.route,
      description: Strings.t(K.serviceComingSoon)
    })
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

        Text(this.title())
          .fontSize(this.theme.scaled(20))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding({ left: 8, right: 16, top: 6, bottom: 6 })
      .alignItems(VerticalAlign.Center)

      Stack() {
        if (this.entry() !== null) {
          this.bodyOf(this.entry() as SubPageEntry)
        } else {
          this.missing()
        }
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
