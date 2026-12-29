import { ProxyGroup, ProxyNode } from '../../services/Models';
import { ProxiesState } from '../../services/state/ProxiesState';

/** View-local projection. Search, empty states and grids share the same sorted nodes.
 * ProxiesState advances revision for selection, probes, filters and style changes.
 */
export class ProxyDisplayCache {
  private revision: number = -1;
  private groups: Map<string, ProxyGroup> = new Map<string, ProxyGroup>();
  private visible: ProxyGroup[] | null = null;
  private nodes: Map<string, ProxyNode[]> = new Map<string, ProxyNode[]>();

  private refresh(state: ProxiesState, revision: number): void {
    if (revision === this.revision) {
      return;
    }
    this.revision = revision;
    this.visible = null;
    this.nodes.clear();
    this.groups.clear();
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

  selected(state: ProxiesState, revision: number, name: string): string {
    this.refresh(state, revision);
    return this.groups.get(name)?.now ?? '';
  }
}
