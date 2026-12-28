/**
 * Mesh / Tailscale RPC facade (WS8) — the only place that knows the
 * `mesh.*` wire shapes. Calls go through `ConcordCore.get().request(...)`
 * (docs/ARCHITECTURE.md §6.1); every method rejects with RpcError on failure
 * (branch on `err.kind`).
 *
 * Methods (concord pin schema/api.json, network is always "tailscale"):
 *   mesh.status      {network}                    -> MeshStatus
 *   mesh.watch       {network} (via ConcordCore.watchMesh) -> MeshStatus stream
 *   mesh.login       {network}                    -> {}
 *   mesh.logout      {network}                    -> {}
 *   mesh.setExitNode {network, exitNode}          -> {}   (peer addr/name, "auto:any", or "")
 *   mesh.ping        {network, addr, timeoutMs}   -> MeshPingResult {latencyUs, path, via}
 *
 * tailscaleInbound (schema TailscaleInbound {tcp:int[], udp:int[]}) is only a
 * config.apply field (source.whole/compose/fallback.tailscaleInbound; the
 * schema's ConfigPatchParams has no tailscale field, and a core a host drives
 * takes the inbound table from apply only). `applyTailscaleInbound` re-applies
 * the selected profile through config.apply with that table, the same way
 * ConcordCore.applyConfig builds source.whole plus the inbound field.
 */
import { ConcordCore, Params } from './ConcordCore';
import { RpcParams } from './JsonRpc';
import { AppStore } from './AppStore';
import { MeshStatus, RpcError, parseMeshStatus } from './models/CoreModels';
import { MeshPingResult, parseMeshPingResult } from './models/MeshModels';

export class MeshApi {
  static readonly NETWORK: string = 'tailscale';

  /** mesh.status {network:"tailscale"} -> MeshStatus (null when the reply is empty). */
  static async status(): Promise<MeshStatus | null> {
    const params: RpcParams = new Params().set('network', MeshApi.NETWORK).build();
    const result: Object | null = await ConcordCore.get().request('mesh.status', params);
    return parseMeshStatus(result);
  }

  /** mesh.login {network:"tailscale"} — start an interactive login (login link arrives via mesh.watch). */
  static async login(): Promise<void> {
    const params: RpcParams = new Params().set('network', MeshApi.NETWORK).build();
    await ConcordCore.get().request('mesh.login', params);
  }

  /** mesh.logout {network:"tailscale"} — sign this device out of the tailnet. */
  static async logout(): Promise<void> {
    const params: RpcParams = new Params().set('network', MeshApi.NETWORK).build();
    await ConcordCore.get().request('mesh.logout', params);
  }

  /** mesh.setExitNode {network, exitNode} — exitNode: peer address/name, "auto:any", or "" for none. */
  static async setExitNode(exitNode: string): Promise<void> {
    const params: RpcParams = new Params()
      .set('network', MeshApi.NETWORK)
      .set('exitNode', exitNode)
      .build();
    await ConcordCore.get().request('mesh.setExitNode', params);
  }

  /** mesh.ping {network, addr, timeoutMs} -> MeshPingResult. */
  static async ping(addr: string, timeoutMs: number = 5000): Promise<MeshPingResult | null> {
    const params: RpcParams = new Params()
      .set('network', MeshApi.NETWORK)
      .set('addr', addr)
      .set('timeoutMs', timeoutMs)
      .build();
    const result: Object | null = await ConcordCore.get().request('mesh.ping', params, timeoutMs + 5000);
    return parseMeshPingResult(result);
  }

  /**
   * Re-applies the selected profile with the whole tailscaleInbound table
   * (schema: config.apply source.whole {path, selection, options, tailscaleInbound}).
   * Returns false when no profile is selected (nothing to apply).
   * Note: the core takes the inbound table from this call only, so an
   * unchanged profile still needs this apply for the ports to take effect.
   */
  static async applyTailscaleInbound(tcp: number[], udp: number[]): Promise<boolean> {
    const store: AppStore = AppStore.get();
    let path: string = '';
    for (let i = 0; i < store.profiles.length; i++) {
      if (store.profiles[i].id === store.selectedProfileId) {
        path = store.profiles[i].path;
        break;
      }
    }
    if (path === '') {
      return false;
    }
    const selection: Record<string, Object> = {};
    if (store.general !== null) {
      const keys: string[] = Object.keys(store.general.selections);
      for (let i = 0; i < keys.length; i++) {
        selection[keys[i]] = store.general.selections[keys[i]];
      }
    }
    const inbound: RpcParams = new Params().set('tcp', tcp.slice()).set('udp', udp.slice()).build();
    const options: RpcParams = new Params().build();
    const whole: RpcParams = new Params()
      .set('path', path)
      .set('selection', selection)
      .set('options', options)
      .set('tailscaleInbound', inbound)
      .build();
    const source: RpcParams = new Params().set('whole', whole).build();
    const params: RpcParams = new Params().set('source', source).build();
    await ConcordCore.get().request('config.apply', params, 30000);
    return true;
  }

  /** User-facing error text for a failed mesh RPC (RpcError -> "message (kind)"). */
  static errorMessage(err: Object): string {
    if (err instanceof RpcError) {
      const e: RpcError = err as RpcError;
      return e.kind !== '' ? e.message + ' (' + e.kind + ')' : e.message;
    }
    if (err instanceof Error) {
      return (err as Error).message;
    }
    return String(err);
  }
}
