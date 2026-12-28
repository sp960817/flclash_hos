/**
 * Proxies list view (FlClash v0.9.7 `views/proxies/list.dart`): every visible
 * group as a rounded raised block whose header row folds / unfolds its node
 * grid (ProxiesState.unfold). The header carries the group icon, the group
 * name with the current pick under it, and — once expanded — a compact tonal
 * delay-test button beside the rotating chevron. Collapsed groups show their
 * type label in that slot instead. Tapping the header toggles the block.
 *
 * Subscribes to AppStore and mirrors `ProxiesState.revision` into `@State rev`;
 * the getters read `rev` so the list, the unfold state, the group spinners and
 * each card's latency re-evaluate on every ProxiesState render.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { ProxyGroup, ProxyNode } from '../../services/Models';
import { ProxiesState, ensureProxiesState } from '../../services/state/ProxiesState';
import { ProxyNodeCard } from './ProxyCard';
import { GroupIcon } from './GroupIcon';

@Component
export struct ProxiesListView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State rev: number = 0;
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
    if (this.rev < 0) {
      return [];
    }
    if (this.ps.searchText.trim() === '') {
      return this.ps.groups;
    }
    return this.ps.groups.filter((group: ProxyGroup) => this.ps.displayNodes(group).length > 0);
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

  private isUnfolded(name: string): boolean {
    return this.rev >= 0 && (this.ps.searchText.trim() !== '' || this.ps.isUnfolded(name));
  }

  private nodesOf(name: string): ProxyNode[] {
    if (this.rev < 0) {
      return [];
    }
    const g: ProxyGroup | null = this.ps.findGroup(name);
    return g !== null ? this.ps.displayNodes(g) : [];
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

  private toggleGroup(name: string): void {
    if (this.ps.searchText.trim() === '') {
      this.ps.toggleUnfold(name);
    }
  }

  /** Group block sits one level under the node cards in either brightness. */
  private groupBg(): string {
    return this.theme.isDark ? this.theme.colors.surface : this.theme.colors.surfaceContainer;
  }

  @Builder
  groupDelayButton(name: string) {
    Row() {
      if (this.isGroupTesting(name)) {
        LoadingProgress()
          .width(16)
          .height(16)
          .color(this.theme.colors.primary)
      } else {
        Image($r('app.media.ic_reset'))
          .width(17)
          .height(17)
          .fillColor(this.theme.colors.primary)
          .objectFit(ImageFit.Contain)
      }
    }
    .width(34)
    .height(34)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .borderRadius(17)
    .backgroundColor(this.theme.colors.primaryContainer)
    .accessibilityText(Strings.t(K.delayTest))
    .onClick(() => {
      this.ps.testGroup(name);
    })
  }

  @Builder
  groupChevron(name: string) {
    Row() {
      Image($r('app.media.ic_chevron_right'))
        .width(18)
        .height(18)
        .fillColor(this.theme.colors.onSurfaceVariant)
        .objectFit(ImageFit.Contain)
        .rotate({ angle: this.isUnfolded(name) ? 90 : 0 })
    }
    .width(34)
    .height(34)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .borderRadius(17)
    .accessibilityText(this.isUnfolded(name) ? Strings.t(K.showLess) : Strings.t(K.showMore))
    .onClick(() => {
      this.toggleGroup(name);
    })
  }

  build() {
    List({ space: 8 }) {
      if (this.groupsList().length === 0) {
        ListItem() {
          Text(Strings.t(K.noData))
            .width('100%')
            .textAlign(TextAlign.Center)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .padding(16)
        }
      }
      ForEach(this.groupsList(), (g: ProxyGroup) => {
        ListItem() {
          Column() {
            // ---- header row: icon · name/pick · type or actions · chevron ----
            Row({ space: 10 }) {
              if (this.iconStyle() !== 'hidden') {
                GroupIcon({
                  src: g.icon !== undefined ? g.icon : '',
                  groupName: g.name,
                  iconStyle: this.iconStyle(),
                  boxSize: 40
                })
              }
              Column({ space: 2 }) {
                Text(g.name)
                  .fontSize(this.theme.scaled(16))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (this.groupNow(g.name) !== '') {
                  Text(this.groupNow(g.name))
                    .fontSize(this.theme.scaled(12))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .onClick(() => {
                this.toggleGroup(g.name);
              })

              Row({ space: 4 }) {
                if (this.isUnfolded(g.name)) {
                  this.groupDelayButton(g.name)
                } else if (g.type !== '') {
                  Text(g.type)
                    .fontSize(this.theme.scaled(12))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                    .padding({ right: 2 })
                }
                this.groupChevron(g.name)
              }
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 12, bottom: 12 })
            .alignItems(VerticalAlign.Center)

            // ---- unfolded node grid ----
            if (this.isUnfolded(g.name)) {
              if (this.nodesOf(g.name).length === 0) {
                Text(Strings.t(K.noData))
                  .fontSize(this.theme.scaled(12))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .width('100%')
                  .padding({ left: 10, right: 10, bottom: 12 })
              } else {
                Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Start }) {
                  ForEach(this.nodesOf(g.name), (node: ProxyNode) => {
                    ProxyNodeCard({
                      name: node.name,
                      nodeType: node.type,
                      groupName: g.name,
                      pinned: this.pinned(g.name, node.name),
                      selected: this.groupNow(g.name) === node.name,
                      cardType: this.cardType(),
                      iconStyle: this.iconStyle(),
                      layout: this.layout(),
                      delay: this.delayOf(node.name, g.name),
                      hasDelay: this.hasDelay(node.name, g.name),
                      testing: this.isTesting(node.name, g.name),
                      onSelect: (name: string) => {
                        this.ps.select(g.name, name);
                      },
                      onTest: (name: string) => {
                        this.ps.testNode(name, g.name);
                      },
                      onDefinition: (name: string) => {
                        this.onDefinition(name);
                      }
                    })
                  }, (node: ProxyNode) => JSON.stringify([node.name, node.type]))
                }
                .width('100%')
                .padding({ left: 10, right: 10, top: 2, bottom: 2 })
              }
            }
          }
          .width('100%')
          .backgroundColor(this.groupBg())
          .borderRadius(22)
          .clip(true)
        }
      }, (g: ProxyGroup) => g.name)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 14, right: 14, top: 6, bottom: 16 })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}
