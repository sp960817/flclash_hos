/**
 * Proxies tab view (FlClash v0.9.7 `views/proxies/tab.dart`): a horizontal
 * strip of group tabs, the active group's header (type, current pick, group
 * delay test) and a wrapping grid of ProxyNodeCard.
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
import { GroupIcon } from './GroupIcon';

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

  private groupType(name: string): string {
    if (this.rev < 0) {
      return '';
    }
    const g: ProxyGroup | null = this.ps.findGroup(name);
    return g !== null ? g.type : '';
  }

  private groupIcon(name: string): string {
    if (this.rev < 0) {
      return '';
    }
    const g: ProxyGroup | null = this.ps.findGroup(name);
    return g !== null && g.icon !== undefined ? g.icon : '';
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

  private isGroupTesting(name: string): boolean {
    return this.rev >= 0 ? this.ps.isGroupTesting(name) : false;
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

  private headerLine(name: string): string {
    const now: string = this.groupNow(name);
    const type: string = this.groupType(name);
    return now !== '' ? type + ' · ' + now : type;
  }

  @Builder
  tabStrip() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.groupsList(), (g: ProxyGroup) => {
          Text(g.name)
            .fontSize(this.theme.scaled(13))
            .fontWeight(g.name === this.activeName() ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(g.name === this.activeName() ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .padding({ left: 14, right: 14, top: 8, bottom: 8 })
            .borderRadius(16)
            .backgroundColor(g.name === this.activeName() ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
            .onClick(() => {
              this.ps.setActiveGroup(g.name);
            })
        }, (g: ProxyGroup) => g.name)
      }
      .padding({ left: 16, right: 16, top: 4, bottom: 6 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  groupHeader(name: string) {
    Row({ space: 8 }) {
      if (this.iconStyle() !== 'hidden') {
        GroupIcon({
          src: this.groupIcon(name),
          groupName: name,
          iconStyle: this.iconStyle(),
          boxSize: 36
        })
      }
      Column({ space: 2 }) {
        Text(name)
          .fontSize(this.theme.scaled(16))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.headerLine(name))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Row({ space: 4 }) {
        if (this.isGroupTesting(name)) {
          LoadingProgress()
            .width(16)
            .height(16)
            .color(this.theme.colors.primary)
        } else {
          Image($r('app.media.ic_reset'))
            .width(16)
            .height(16)
            .fillColor(this.theme.colors.primary)
            .objectFit(ImageFit.Contain)
        }
        Text(Strings.t(K.delayTest))
          .fontSize(this.theme.scaled(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
      }
      .padding({ left: 10, right: 12, top: 7, bottom: 7 })
      .borderRadius(16)
      .backgroundColor(this.theme.colors.primaryContainer)
      .onClick(() => {
        this.ps.testGroup(name);
      })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 8, bottom: 4 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Column() {
      this.tabStrip()
      if (this.hasActive()) {
        this.groupHeader(this.activeName())
        Refresh({ refreshing: $$this.refreshing }) {
          Scroll() {
            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Start }) {
              if (this.currentNodes().length === 0) {
                Text(Strings.t(K.noData))
                  .width('100%')
                  .textAlign(TextAlign.Center)
                  .fontColor(this.theme.colors.onSurfaceVariant)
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
            .padding({ left: 16, right: 16, top: 4, bottom: 16 })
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
