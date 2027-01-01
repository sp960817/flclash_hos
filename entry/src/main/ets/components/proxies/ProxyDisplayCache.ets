import { ProxyGroup, ProxyNode } from '../../services/Models';
import { ProxiesState } from '../../services/state/ProxiesState';

/** One proxy card's precomputed display state for the current revision. */
export class ProxyCardSpec {
  key: string = '';
  name: string = '';
  nodeType: string = '';
  unavailable: string = '';
  pinned: boolean = false;
  selected: boolean = false;
  delay: number = 0;
  hasDelay: boolean = false;
  testing: boolean = false;
}

/**
 * One virtualized row: either a group header / empty hint in the list view, or
 * a row of up to N proxy cards. All card getters are resolved once per
 * ProxiesState revision instead of per card build/ForEach iteration.
 */
export class ProxyListRow {
  kind: string = 'nodes'; // 'header' | 'nodes' | 'empty'
  key: string = '';
  groupName: string = '';
  groupType: string = '';
  groupNow: string = '';
  groupIcon: string = '';
  unfolded: boolean = false;
  groupTesting: boolean = false;
  cardType: string = 'standard';
  iconStyle: string = 'filled';
  layout: string = 'standard';
  cards: ProxyCardSpec[] = [];
  bottomRounded: boolean = false;
  marginBottom: boolean = false;
}

/** View-local projection. Search, empty states and grids share the same sorted nodes.
 * ProxiesState advances revision for selection, probes, filters and style changes.
 */
export class ProxyDisplayCache {
  private revision: number = -1;
  private groups: Map<string, ProxyGroup> = new Map<string, ProxyGroup>();
  private visible: ProxyGroup[] | null = null;
  private nodes: Map<string, ProxyNode[]> = new Map<string, ProxyNode[]>();
  private tabCache: ProxyListRow[] | null = null;
  private listCache: ProxyListRow[] | null = null;

  private refresh(state: ProxiesState, revision: number): void {
    if (revision === this.revision) {
      return;
    }
    this.revision = revision;
    this.visible = null;
    this.nodes.clear();
    this.groups.clear();
    this.tabCache = null;
    this.listCache = null;
    for (const group of state.groups) {
      this.groups.set(group.name, group);
    }
  }

  filteredGroups(state: ProxiesState, revision: number): ProxyGroup[] {
    this.refresh(state, revision);
    if (this.visible === null) {
      this.visible = state.searchText.trim() === '' ? state.groups :
        state.groups.filter((group: ProxyGroup) => this.nodesOf(state, revision, group.name).length > 0);
    }
    return this.visible;
  }

  nodesOf(state: ProxiesState, revision: number, name: string): ProxyNode[] {
    this.refresh(state, revision);
    const cached = this.nodes.get(name);
    if (cached !== undefined) {
      return cached;
    }
    const group = this.groups.get(name);
    const result: ProxyNode[] = group === undefined ? [] : state.displayNodes(group);
    this.nodes.set(name, result);
    return result;
  }

  private columns(layout: string): number {
    if (layout === 'loose') {
      return 1;
    }
    if (layout === 'tight') {
      return 3;
    }
    return 2;
  }

  private buildNodeRows(state: ProxiesState, group: ProxyGroup, nodes: ProxyNode[],
    layout: string, cardType: string, iconStyle: string): ProxyListRow[] {
    const out: ProxyListRow[] = [];
    const cols: number = this.columns(layout);
    const info = state.groupInfo(group.name);
    for (let i = 0; i < nodes.length; i += cols) {
      const row = new ProxyListRow();
      row.kind = 'nodes';
      row.groupName = group.name;
      row.cardType = cardType;
      row.iconStyle = iconStyle;
      row.layout = layout;
      const end: number = Math.min(i + cols, nodes.length);
      let signature: string = '';
      for (let j = i; j < end; j++) {
        const node: ProxyNode = nodes[j];
        const probeKey: string = state.probeKey(node.name, group.name);
        const spec = new ProxyCardSpec();
        spec.name = node.name;
        spec.nodeType = node.type;
        spec.unavailable = state.unavailable.get(node.name) ?? '';
        spec.pinned = info !== null && info.fixed === node.name;
        spec.selected = group.now === node.name;
        spec.delay = state.delayForKey(probeKey);
        spec.hasDelay = state.hasDelayForKey(probeKey);
        spec.testing = state.isTestingKey(probeKey);
        spec.key = node.name + '\u0003' + node.type + '\u0003' + spec.unavailable;
        row.cards.push(spec);
        signature += spec.unavailable + '\u0004' + spec.name + '\u0004' + spec.nodeType + '\u0004' +
          (spec.pinned ? '1' : '0') + (spec.selected ? '1' : '0') +
          (spec.hasDelay ? '1' : '0') + (spec.testing ? '1' : '0') +
          '\u0004' + spec.delay.toString() + '\u0005';
      }
      row.key = 'n|' + group.name + '|' + i.toString() + '|' + cardType + '|' + iconStyle + '|' + layout +
        '|' + signature;
      out.push(row);
    }
    return out;
  }

  /** Rows for the active group in the tab view, computed once per revision. */
  tabRows(state: ProxiesState, revision: number): ProxyListRow[] {
    this.refresh(state, revision);
    if (this.tabCache === null) {
      const name: string = state.activeGroup;
      const group: ProxyGroup | undefined = this.groups.get(name);
      if (name === '' || group === undefined) {
        this.tabCache = [];
      } else {
        const nodes: ProxyNode[] = this.nodesOf(state, revision, name);
        this.tabCache = this.buildNodeRows(state, group, nodes,
          state.style.layout, state.style.cardType, state.style.iconStyle);
      }
    }
    return this.tabCache;
  }

  /**
   * Flattened rows for the list view: group header, node-card rows and the
   * empty hint are all virtualized by one LazyForEach.
   */
  listRows(state: ProxiesState, revision: number): ProxyListRow[] {
    this.refresh(state, revision);
    if (this.listCache !== null) {
      return this.listCache;
    }
    const out: ProxyListRow[] = [];
    const searchActive: boolean = state.searchText.trim() !== '';
    const groups: ProxyGroup[] = this.filteredGroups(state, revision);
    const layout: string = state.style.layout;
    const cardType: string = state.style.cardType;
    const iconStyle: string = state.style.iconStyle;
    for (const g of groups) {
      const unfolded: boolean = searchActive || state.isUnfolded(g.name);
      const header = new ProxyListRow();
      header.kind = 'header';
      header.groupName = g.name;
      header.groupType = g.type;
      header.groupNow = g.now ?? '';
      header.groupIcon = g.icon !== undefined ? g.icon : '';
      header.unfolded = unfolded;
      header.groupTesting = state.isGroupTesting(g.name);
      header.cardType = cardType;
      header.iconStyle = iconStyle;
      header.layout = layout;
      header.bottomRounded = !unfolded;
      header.marginBottom = !unfolded;
      header.key = 'h|' + g.name + '|' + g.type + '|' + header.groupNow + '|' + header.groupIcon + '|' +
        (unfolded ? '1' : '0') + (header.groupTesting ? '1' : '0') + '|' + cardType + '|' + iconStyle + '|' + layout;
      out.push(header);
      if (!unfolded) {
        continue;
      }
      const nodes: ProxyNode[] = this.nodesOf(state, revision, g.name);
      if (nodes.length === 0) {
        const empty = new ProxyListRow();
        empty.kind = 'empty';
        empty.groupName = g.name;
        empty.cardType = cardType;
        empty.iconStyle = iconStyle;
        empty.layout = layout;
        empty.bottomRounded = true;
        empty.marginBottom = true;
        empty.key = 'e|' + g.name + '|' + cardType + '|' + iconStyle + '|' + layout;
        out.push(empty);
        continue;
      }
      const rows: ProxyListRow[] = this.buildNodeRows(state, g, nodes, layout, cardType, iconStyle);
      for (let i = 0; i < rows.length; i++) {
        const last: boolean = i === rows.length - 1;
        rows[i].bottomRounded = last;
        rows[i].marginBottom = last;
        rows[i].key += '|b' + (last ? '1' : '0');
        out.push(rows[i]);
      }
    }
    this.listCache = out;
    return out;
  }
}
