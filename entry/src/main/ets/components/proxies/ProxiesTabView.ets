/**
 * Proxies tab view (FlClash v0.9.7 `views/proxies/tab.dart` + `group_tabs.dart`):
 * a horizontal strip of pill group chips over the active group's wrapping grid
 * of proxy cards. The official tab view has no separate group-header row: the
 * selected chip carries the group name and the app bar owns the delay test;
 * pulling the grid down still runs the active group's delay test.
 *
 * Subscribes to AppStore and mirrors `ProxiesState.revision` into `@State rev`;
 * the row snapshot is rebuilt once per revision and virtualized through
 * LazyForEach (only visible/cached card rows are created), so large groups no
 * longer build every ProxyNodeCard or recompute probe keys per card.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { ProxyGroup } from '../../services/Models';
import { ProxiesState, ensureProxiesState } from '../../services/state/ProxiesState';
import { EmptyState } from '../common/EmptyState';
import { LiveListSource } from '../requests/LiveListSource';
import { ProxyCardSpec, ProxyDisplayCache, ProxyListRow } from './ProxyDisplayCache';
import { ProxyNodeCard } from './ProxyCard';

@Component
export struct ProxiesTabView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State refreshing: boolean = false;
  @State rev: number = 0;
  @State hasRows: boolean = false;
  @Prop @Watch('onVisibleChanged') visible: boolean = true;
  /** Bubbles long-press → proxy.definition up to ProxiesView's sheet. */
  onDefinition: (name: string) => void = () => {
  };
  private store: AppStore = AppStore.get();
  private display: ProxyDisplayCache = new ProxyDisplayCache();
  private ps: ProxiesState = ensureProxiesState();
  private rows: LiveListSource<ProxyListRow> = new LiveListSource<ProxyListRow>();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.rev = this.ps.revision;
    if (this.visible) {
      this.refreshRows();
      this.subscribeStore();
    }
  }

  onVisibleChanged(): void {
    if (!this.visible) {
      if (this.unsub !== null) {
        this.unsub();
        this.unsub = null;
      }
      return;
    }
    this.rev = this.ps.revision;
    this.refreshRows();
    this.subscribeStore();
  }

  private subscribeStore(): void {
    if (this.unsub !== null) {
      return;
    }
    this.unsub = this.store.subscribe(() => {
      if (this.rev !== this.ps.revision) {
        this.rev = this.ps.revision;
        this.refreshRows();
      }
    }, ['proxies']);
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private refreshRows(): void {
    const next: ProxyListRow[] = this.display.tabRows(this.ps, this.ps.revision);
    this.hasRows = next.length > 0;
    this.rows.replace(next);
  }

  // ---- rev-bound getters (read `rev` so ArkUI tracks ProxiesState renders) --

  private groupsList(): ProxyGroup[] {
    return this.rev >= 0 ? this.ps.groups : [];
  }

  private activeName(): string {
    return this.rev >= 0 ? this.ps.activeGroup : '';
  }

  private hasActive(): boolean {
    return this.rev >= 0 && this.activeName() !== '';
  }

  private chipBg(name: string): string {
    if (name === this.activeName()) {
      return this.theme.colors.primary;
    }
    // Raised card surface role in both modes (matches Card.ets / ProxyCard).
    return this.theme.colors.surface;
  }

  @Builder
  tabStrip() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.groupsList(), (g: ProxyGroup) => {
          Button({ type: ButtonType.Capsule }) {
            Text(g.name)
              .fontSize(this.theme.scaled(15))
              .fontWeight(FontWeight.Medium)
              .fontColor(g.name === this.activeName()
                ? this.theme.colors.onPrimary
                : this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .height(40)
          .constraintSize({ minWidth: 64 })
          .padding({ left: 16, right: 16 })
          .borderRadius(20)
          .backgroundColor(this.chipBg(g.name))
          .onClick(() => {
            this.ps.setActiveGroup(g.name);
          })
        }, (g: ProxyGroup) => g.name)
      }
      .padding({ left: 16, right: 16, top: 2, bottom: 8 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .align(Alignment.Start)
  }

  @Builder
  nodeRow(row: ProxyListRow) {
    Row() {
      ForEach(row.cards, (card: ProxyCardSpec) => {
        ProxyNodeCard({
          name: card.name,
          nodeType: card.nodeType,
          unavailable: card.unavailable,
          groupName: row.groupName,
          pinned: card.pinned,
          selected: card.selected,
          cardType: row.cardType,
          iconStyle: row.iconStyle,
          layout: row.layout,
          delay: card.delay,
          hasDelay: card.hasDelay,
          testing: card.testing,
          onSelect: (name: string) => {
            this.ps.select(row.groupName, name);
          },
          onTest: (name: string) => {
            this.ps.testNode(name, row.groupName);
          },
          onDefinition: (name: string) => {
            this.onDefinition(name);
          }
        })
      }, (card: ProxyCardSpec) => card.key)
    }
    .width('100%')
    .justifyContent(FlexAlign.SpaceBetween)
    .alignItems(VerticalAlign.Top)
  }

  build() {
    Column() {
      this.tabStrip()
      if (this.hasActive()) {
        Refresh({ refreshing: $$this.refreshing }) {
          if (this.hasRows) {
            List() {
              LazyForEach(this.rows, (row: ProxyListRow) => {
                ListItem() {
                  this.nodeRow(row)
                }
              }, (row: ProxyListRow) => row.key)
            }
            .width('100%')
            .height('100%')
            .padding({ left: 16, right: 16, top: 4, bottom: this.theme.navFloating() ? 104 : 16 })
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
          } else {
            List() {
              ListItem() {
                Text(Strings.t(K.noData))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .padding(16)
              }
            }
            .width('100%')
            .height('100%')
            .padding({ left: 16, right: 16, top: 4, bottom: this.theme.navFloating() ? 104 : 16 })
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
          }
        }
        .layoutWeight(1)
        .width('100%')
        .onRefreshing(() => {
          this.ps.testGroup(this.activeName()).finally(() => {
            this.refreshing = false;
          });
        })
      } else {
        EmptyState({
          title: Strings.t(K.proxies),
          description: Strings.t(K.nullTip, [Strings.t(K.proxies)])
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
