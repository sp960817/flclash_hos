/**
 * Proxies tab view (FlClash v0.9.7 `views/proxies/tab.dart` + `group_tabs.dart`):
 * a horizontal strip of pill group chips over the active group's wrapping grid
 * of proxy cards. The official tab view has no separate group-header row: the
 * selected chip carries the group name and the app bar owns the delay test;
 * pulling the grid down still runs the active group's delay test.
 *
 * Subscribes to AppStore itself and mirrors `ProxiesState.revision` into
 * `@State rev`. Every getter below reads `rev` first, so both the parent's
 * build and the ForEach item closures are re-evaluated on each ProxiesState
 * render (proxy.watch delta, delay.test result, style
 * change) while the group objects in `groups` stay plain (non-observed) data.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { ProxyGroup, ProxyNode } from '../../services/Models';
import { ProxiesState, ensureProxiesState } from '../../services/state/ProxiesState';
import { EmptyState } from '../common/EmptyState';
import { ProxyNodeCard } from './ProxyCard';

@Component
export struct ProxiesTabView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State refreshing: boolean = false;
  @State rev: number = 0;
  /** Bubbles long-press → proxy.definition up to ProxiesView's sheet. */
  onDefinition: (name: string) => void = () => {
  };
  private store: AppStore = AppStore.get();
  private ps: ProxiesState = ensureProxiesState();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.rev = this.ps.revision;
    this.unsub = this.store.subscribe(() => {
      if (this.rev !== this.ps.revision) {
        this.rev = this.ps.revision;
      }
    });
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  // ---- rev-bound getters (read `rev` so ArkUI tracks ProxiesState renders) --

  private groupsList(): ProxyGroup[] {
    return this.rev >= 0 ? this.ps.groups : [];
  }

  private activeName(): string {
    return this.rev >= 0 ? this.ps.activeGroup : '';
  }

  private pinned(group: string, node: string): boolean {
    return this.rev >= 0 && this.ps.groupInfo(group)?.fixed === node;
  }

  private groupNow(name: string): string {
    if (this.rev < 0) {
      return '';
    }
    const g: ProxyGroup | null = this.ps.findGroup(name);
    return g !== null && g.now !== undefined ? g.now : '';
  }

  private currentNodes(): ProxyNode[] {
    if (this.rev < 0) {
      return [];
    }
    const g: ProxyGroup | null = this.ps.findGroup(this.ps.activeGroup);
    return g !== null ? this.ps.displayNodes(g) : [];
  }

  private hasActive(): boolean {
    return this.rev >= 0 && this.activeName() !== '';
  }

  private delayOf(name: string, group: string): number {
    return this.rev >= 0 ? this.ps.delayOf(name, group) : 0;
  }

  private hasDelay(name: string, group: string): boolean {
    return this.rev >= 0 ? this.ps.hasDelay(name, group) : false;
  }

  private isTesting(name: string, group: string): boolean {
    return this.rev >= 0 ? this.ps.isTesting(name, group) : false;
  }

  private cardType(): string {
    return this.rev >= 0 ? this.ps.style.cardType : 'standard';
  }

  private iconStyle(): string {
    return this.rev >= 0 ? this.ps.style.iconStyle : 'filled';
  }

  private layout(): string {
    return this.rev >= 0 ? this.ps.style.layout : 'standard';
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
          Row() {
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
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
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

  build() {
    Column() {
      this.tabStrip()
      if (this.hasActive()) {
        Refresh({ refreshing: $$this.refreshing }) {
          Scroll() {
            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Start }) {
              if (this.currentNodes().length === 0) {
                Text(Strings.t(K.noData))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .padding(16)
              }
              ForEach(this.currentNodes(), (node: ProxyNode) => {
                ProxyNodeCard({
                  name: node.name,
                  nodeType: node.type,
                  groupName: this.activeName(),
                  pinned: this.pinned(this.activeName(), node.name),
                  selected: this.groupNow(this.activeName()) === node.name,
                  cardType: this.cardType(),
                  iconStyle: this.iconStyle(),
                  layout: this.layout(),
                  delay: this.delayOf(node.name, this.activeName()),
                  hasDelay: this.hasDelay(node.name, this.activeName()),
                  testing: this.isTesting(node.name, this.activeName()),
                  onSelect: (name: string) => {
                    this.ps.select(this.activeName(), name);
                  },
                  onTest: (name: string) => {
                    this.ps.testNode(name, this.activeName());
                  },
                  onDefinition: (name: string) => {
                    this.onDefinition(name);
                  }
                })
              }, (node: ProxyNode) => JSON.stringify([node.name, node.type]))
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 4, bottom: this.theme.navFloating() ? 104 : 16 })
          }
          .width('100%')
          .height('100%')
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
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
