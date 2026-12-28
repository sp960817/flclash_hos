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
 * Subscribes to AppStore so a later change to the device-local icon sets
 * (IconSetsPage add / sync / remove) re-resolves the icon in place.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { AppStore } from '../../services/AppStore';
import { ProfilesState } from '../../services/state/ProfilesState';
import { IconSet } from '../../services/models/ProfileModels';
import { ResolvedIcon, resolveIcon, groupMonogram, mediaResource } from '../../services/IconResolver';

function iconSetsSignature(sets: IconSet[]): string {
  let count: number = 0;
  let stamp: number = 0;
  for (let i = 0; i < sets.length; i++) {
    count += sets[i].icons.length;
    stamp += sets[i].lastUpdateMs;
  }
  return sets.length.toString() + '|' + count.toString() + '|' + stamp.toString();
}

@Component
export struct GroupIcon {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop @Watch('onSourceChanged') src: string = '';
  @Prop @Watch('onSourceChanged') groupName: string = '';
  /** filled | plain | hidden */
  @Prop iconStyle: string = 'filled';
  @Prop boxSize: number = 30;
  @State failed: boolean = false;
  @State sets: IconSet[] = [];
  private store: AppStore = AppStore.get();
  private state: ProfilesState = ProfilesState.ensure();
  private sig: string = '';
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.pullSets();
    this.unsub = this.store.subscribe(() => {
      this.pullSets();
    });
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private pullSets(): void {
    const list: IconSet[] = this.state.iconSets;
    const next: string = iconSetsSignature(list);
    if (next !== this.sig) {
      this.sig = next;
      // New array reference so @State re-renders the icon.
      this.sets = list.slice();
      this.failed = false;
    }
  }

  onSourceChanged(): void {
    this.failed = false;
  }

  private resolved(): ResolvedIcon {
    return resolveIcon(this.src, this.sets);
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
      if (this.resolved().kind === 'url') {
        if (!this.failed) {
          Image(this.resolved().url)
            .width(this.innerSize())
            .height(this.innerSize())
            .objectFit(ImageFit.Contain)
            .onError(() => {
              this.failed = true;
            })
        } else {
          this.monogram()
        }
      } else if (this.resolved().kind === 'media') {
        Image(mediaResource(this.resolved().mediaKey))
          .width(this.innerSize())
          .height(this.innerSize())
          .fillColor(this.glyphColor())
          .objectFit(ImageFit.Contain)
      } else if (this.resolved().kind === 'text') {
        Text(this.resolved().text)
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
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .borderRadius(this.iconStyle === 'filled' ? this.tileRadius() : 0)
    .backgroundColor(this.iconStyle === 'filled' ? this.theme.colors.surfaceContainerHigh : '#00000000')
  }
}
