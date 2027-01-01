/**
 * Proxies list view (FlClash v0.9.7 `views/proxies/list.dart`): every visible
 * group as a rounded raised block whose header row folds / unfolds its node
 * grid (ProxiesState.unfold). The header carries the group icon, the group
 * name with the current pick under it, and — once expanded — a compact tonal
 * delay-test button beside the rotating chevron. Collapsed groups show their
 * type label in that slot instead. Tapping the header toggles the block.
 *
 * Subscribes to AppStore and mirrors `ProxiesState.revision` into `@State rev`.
 * Group headers, node-card rows and empty hints are flattened into one
 * LazyForEach, with all per-node probe/delay state precomputed once per
 * revision in ProxyDisplayCache.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { ProxiesState, ensureProxiesState } from '../../services/state/ProxiesState';
import { LiveListSource } from '../requests/LiveListSource';
import { ProxyCardSpec, ProxyDisplayCache, ProxyListRow } from './ProxyDisplayCache';
import { ProxyNodeCard } from './ProxyCard';
import { HeaderAction } from '../common/HeaderAction';
import { GroupIcon } from './GroupIcon';

@Component
export struct ProxiesListView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State rev: number = 0;
  @State hasRows: boolean = false;
  @Prop @Watch('onVisibleChanged') visible: boolean = true;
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
    const next: ProxyListRow[] = this.display.listRows(this.ps, this.ps.revision);
    this.hasRows = next.length > 0;
    this.rows.replace(next);
  }

  private toggleGroup(name: string): void {
    if (this.ps.searchText.trim() === '') {
      this.ps.toggleUnfold(name);
    }
  }

  /** Raised card surface (ThemeManager's raisedSurfaceLevel role) in both modes. */
  private groupBg(): string {
    return this.theme.colors.surface;
  }

  @Builder
  groupDelayButton(name: string, busy: boolean) {
    HeaderAction({
      symbol: $r('sys.symbol.bolt'),
      label: Strings.t(K.delayTest),
      tone: 'accent',
      buttonSize: 36,
      busy: busy,
      onTap: () => {
        this.ps.testGroup(name);
      }
    })
  }

  @Builder
  groupChevron(unfolded: boolean) {
    SymbolGlyph(unfolded ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_forward'))
      .fontSize(18)
      .fontColor([this.theme.colors.onSurfaceVariant])
      .margin({ left: 8, right: 8 })
      .accessibilityText(unfolded ? Strings.t(K.showLess) : Strings.t(K.showMore))
  }

  @Builder
  headerRow(row: ProxyListRow) {
    Row({ space: 10 }) {
      if (row.iconStyle !== 'hidden') {
        GroupIcon({
          src: row.groupIcon,
          groupName: row.groupName,
          iconStyle: row.iconStyle,
          boxSize: 40
        })
      }
      Column({ space: 2 }) {
        Text(row.groupName)
          .fontSize(this.theme.scaled(16))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (row.groupNow !== '') {
          Text(row.groupNow)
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

      Row({ space: 4 }) {
        if (row.unfolded) {
          this.groupDelayButton(row.groupName, row.groupTesting)
        } else if (row.groupType !== '') {
          Text(row.groupType)
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .padding({ right: 2 })
        }
        this.groupChevron(row.unfolded)
      }
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 12, bottom: 12 })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.groupBg())
    .borderRadius({ topLeft: 26, topRight: 26, bottomLeft: row.bottomRounded ? 26 : 0, bottomRight: row.bottomRounded ? 26 : 0 })
    .clip(true)
    .onClick(() => {
      this.toggleGroup(row.groupName);
    })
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
    .padding({ left: 10, right: 10, top: 2, bottom: 2 })
    .backgroundColor(this.groupBg())
    .borderRadius({ topLeft: 0, topRight: 0, bottomLeft: row.bottomRounded ? 26 : 0, bottomRight: row.bottomRounded ? 26 : 0 })
    .clip(true)
  }

  @Builder
  emptyRow() {
    Text(Strings.t(K.noData))
      .fontSize(this.theme.scaled(12))
      .fontColor(this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .width('100%')
      .padding({ left: 10, right: 10, bottom: 12 })
      .backgroundColor(this.groupBg())
      .borderRadius({ topLeft: 0, topRight: 0, bottomLeft: 26, bottomRight: 26 })
      .clip(true)
  }

  build() {
    if (!this.hasRows) {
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
      .padding({ left: 16, right: 16, top: 6, bottom: this.theme.navFloating() ? 104 : 16 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    } else {
      List() {
        LazyForEach(this.rows, (row: ProxyListRow) => {
          ListItem() {
            if (row.kind === 'header') {
              this.headerRow(row)
            } else if (row.kind === 'nodes') {
              this.nodeRow(row)
            } else {
              this.emptyRow()
            }
          }
          .margin({ bottom: row.marginBottom ? 8 : 0 })
        }, (row: ProxyListRow) => row.key)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 6, bottom: this.theme.navFloating() ? 104 : 16 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
  }
}
