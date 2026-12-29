/**
 * FeatureState — the hook later workstreams use to hold their own reactive
 * state without editing AppStore.ets (WS0 owns AppStore.ets).
 *
 * Usage (e.g. WS4 ProxiesState):
 *
 *     export class ProxiesState extends FeatureState {
 *       readonly key: string = 'proxies';
 *       private host: FeatureHost | null = null;
 *       attach(host: FeatureHost): void {
 *         this.host = host;
 *         host.core.onProxies((state: ProxyGroups) => { ...; host.requestRender(); });
 *       }
 *       onCoreConnected(): void { ... }
 *     }
 *
 *     AppStore.get().registerFeature(new ProxiesState());
 *
 * `attach` runs once at registration; `host.requestRender()` triggers the same
 * subscriber notification as `AppStore.notify()` so views subscribed through
 * `AppStore.subscribe()` re-read the feature's fields. `onCoreConnected` /
 * `onCoreDisconnected` fire on every core session transition, so a feature can
 * re-fetch (via `ConcordCore.get().request(method, params)`) after a reconnect
 * or after the single-core hand-over between the UI's local core and the VPN
 * extension's core.
 */
import { ConcordCore } from '../ConcordCore';

/** What a FeatureState gets from AppStore when it attaches. */
export interface FeatureHost {
  /** The single ConcordCore session (local core or the VPN extension's core). */
  readonly core: ConcordCore;
  /** App private files directory (may be '' before AppStore.init ran). */
  readonly filesDir: string;
  /** Asks the store to notify UI subscribers for an optional event topic (coalesce in the feature). */
  requestRender(topic?: string): void;
}

export abstract class FeatureState {
  /** Unique key in the AppStore feature registry (e.g. 'proxies'). */
  abstract readonly key: string;

  /** Called once by AppStore.registerFeature; subscribe to core sinks here. */
  abstract attach(host: FeatureHost): void;

  /** May be called before attach for features registered in the background. */
  onForegroundChanged(active: boolean): void {
  }

  /** Called when the core session becomes connected (initial connect + reconnects). */
  onCoreConnected(): void {
  }

  /** Called when the core session drops (teardown, VPN hand-over, socket loss). */
  onCoreDisconnected(): void {
  }

  /** Called by AppStore.unregisterFeature before the feature is dropped. */
  dispose(): void {
  }
}
