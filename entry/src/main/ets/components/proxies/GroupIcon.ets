/**
 * Proxy-group icon (T4 — FlClash v0.9.7 `lib/views/proxies/list.dart`
 * `_GroupIcon` + `lib/widgets/icon.dart` CommonTargetIcon / GroupMonogram).
 *
 * `src` is the group's `GroupInfo.icon` string (see services/IconResolver for
 * what it may contain). `iconStyle` mirrors ProxiesIconStyle:
 *   filled — rounded tile with the app's surface-container fill;
 *   plain  — bare glyph, primary tint;
 *   hidden — callers skip the component.
 * When the icon is empty / unresolvable / the remote image fails to load, the
 * FlClash monogram (first letter or digit of the group name) is drawn.
 *
 * Shares one AppStore subscription so a later change to the device-local icon sets
 * (IconSetsPage add / sync / remove) re-resolves the icon in place.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { AppStore } from '../../services/AppStore';
import { ProfilesState } from '../../services/state/ProfilesState';
import { IconSet } from '../../services/models/ProfileModels';
import { ResolvedIcon, resolveIcon, groupMonogram, mediaResource } from '../../services/IconResolver';

// Check each set once per notification, independent of the number of groups.
// ProfilesState replaces the icons array on sync and mutates names in place.
class IconSetObserver {
  private listeners: Set<() => void> = new Set<() => void>();
  private unsub: (() => void) | null = null;
  private snapshot: IconSet[] = [];

  watch(listener: () => void): () => void {
    if (this.unsub === null) {
      const state = ProfilesState.ensure();
      this.capture(state.iconSets);
      this.unsub = AppStore.get().subscribe(() => {
        if (this.changed(state.iconSets)) {
          this.capture(state.iconSets);
          this.listeners.forEach((refresh: () => void) => refresh());
        }
      }, ['profiles']);
    }
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
      if (this.listeners.size === 0 && this.unsub !== null) {
        this.unsub();
        this.unsub = null;
        this.snapshot = [];
      }
    };
  }

  private capture(sets: IconSet[]): void {
    this.snapshot = sets.map((set: IconSet) => {
      const copy = new IconSet();
      copy.id = set.id;
      copy.name = set.name;
      copy.icons = set.icons;
      copy.lastUpdateMs = set.lastUpdateMs;
      return copy;
    });
  }

  private changed(sets: IconSet[]): boolean {
    if (sets.length !== this.snapshot.length) {
      return true;
    }
    for (let i = 0; i < sets.length; i++) {
      const old = this.snapshot[i];
      const next = sets[i];
      if (old.id !== next.id || old.name !== next.name || old.icons !== next.icons ||
        old.lastUpdateMs !== next.lastUpdateMs) {
        return true;
      }
    }
    return false;
  }
}

const iconSetObserver = new IconSetObserver();

@Component
export struct GroupIcon {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop @Watch('onSourceChanged') src: string = '';
  @Prop @Watch('onSourceChanged') groupName: string = '';
  /** filled | plain | hidden */
  @Prop iconStyle: string = 'filled';
  @Prop boxSize: number = 30;
  @State failed: boolean = false;
  @State icon: ResolvedIcon = new ResolvedIcon();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.onSourceChanged();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  onSourceChanged(): void {
    const src = this.src.trim().substring(0, 11).toLowerCase();
    const needsSets = src !== '' && !src.startsWith('https://') && !src.startsWith('http://') &&
      !src.startsWith('data:image/');
    if (needsSets && this.unsub === null) {
      this.unsub = iconSetObserver.watch(() => {
        this.icon = resolveIcon(this.src, ProfilesState.ensure().iconSets);
        this.failed = false;
      });
    } else if (!needsSets && this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
    this.icon = resolveIcon(this.src, needsSets ? ProfilesState.ensure().iconSets : []);
    this.failed = false;
  }

  private innerSize(): number {
    if (this.iconStyle === 'filled') {
      // FlClash pads the 36-40dp tile by 6dp a side inside the header height.
      const inner: number = this.boxSize - 12;
      return inner > 0 ? inner : this.boxSize;
    }
    if (this.iconStyle === 'plain') {
      return Math.round(this.boxSize * 0.86);
    }
    return this.boxSize;
  }

  private tileRadius(): number {
    // AppCorner.xl minus the header inset, scaled with the tile.
    return Math.round(this.boxSize * 0.34);
  }

  private glyphColor(): string {
    return this.iconStyle === 'plain' ? this.theme.colors.primary : this.theme.colors.onSurfaceVariant;
  }

  private monoFont(): number {
    return Math.round(this.innerSize() * 0.62);
  }

  @Builder
  monogram() {
    Text(groupMonogram(this.groupName))
      .fontSize(this.monoFont())
      .fontWeight(FontWeight.Medium)
      .fontColor(this.glyphColor())
      .fontFamily(this.theme.fontFamily)
      .maxLines(1)
      .textAlign(TextAlign.Center)
  }

  build() {
    Stack() {
      if (this.icon.kind === 'url') {
        if (!this.failed) {
          Image(this.icon.url)
            .width(this.innerSize())
            .height(this.innerSize())
            .objectFit(ImageFit.Contain)
            .onError(() => {
              this.failed = true;
            })
        } else {
          this.monogram()
        }
      } else if (this.icon.kind === 'media') {
        Image(mediaResource(this.icon.mediaKey))
          .width(this.innerSize())
          .height(this.innerSize())
          .fillColor(this.glyphColor())
          .objectFit(ImageFit.Contain)
      } else if (this.icon.kind === 'text') {
        Text(this.icon.text)
          .fontSize(Math.round(this.innerSize() * 0.82))
          .fontColor(this.glyphColor())
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textAlign(TextAlign.Center)
      } else {
        this.monogram()
      }
    }
    .width(this.boxSize)
    .height(this.boxSize)
    .alignContent(Alignment.Center)
    .borderRadius(this.iconStyle === 'filled' ? this.tileRadius() : 0)
    .backgroundColor(this.iconStyle === 'filled' ? this.theme.colors.surfaceContainerHigh : '#00000000')
  }
}
