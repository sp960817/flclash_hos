/**
 * WS4 ProxyApi — the proxy / provider / delay RPCs the Proxies page needs.
 *
 * Every call goes through the single-core extension point
 * `ConcordCore.get().request(method, params, timeoutMs)` (docs/ARCHITECTURE.md
 * §6.1); stream calls use ConcordCore's built-in stream kinds:
 *   - proxy.select {group, proxy}            → {changed, seq?}
 *   - proxy.definition {name}                → {proxy}
 *   - proxy.states {names?}                  → {proxies: ProxyState[]}
 *   - proxy.groups                           → ProxyGroups
 *   - delay.test {proxy, url?, timeout?, expected?} → DelayResult {name,url,value}
 *   - delay.run {proxies[], url?, timeout?, concurrency?, expected?}
 *       → stream (ConcordCore.watchDelayRun; events on the onDelayRun sink,
 *         ends with {type:'done'}; cancel with unwatch('delayRun'))
 *   - provider.list                          → {providers: ProviderInfo[]}
 *   - provider.get {name}                    → ProviderInfo
 *   - provider.update {name}                 → {}
 *   - provider.healthCheck {name}            → {}
 *   - provider.sideLoad {name, data}         → {}
 *
 * Shapes mirror concord pin 75f4014 `schema/api.json` ($defs as noted above).
 */
import { AppStore } from './AppStore';
import { ConcordCore, Params } from './ConcordCore';
import { ProfilesState } from './state/ProfilesState';
import {
  DelayResult,
  ProxyGroups,
  ProxyState,
  RpcError,
  asRecord,
  emptyProxyGroups,
  parseDelayResult,
  parseProxyGroups,
  parseProxyStates
} from './models/CoreModels';
import { ProviderInfo, parseProviderInfo, parseProviderList } from './models/ProxyModels';

const SELECT_TIMEOUT_MS: number = 10000;
const DEFINITION_TIMEOUT_MS: number = 10000;
const STATES_TIMEOUT_MS: number = 10000;
const PROVIDER_TIMEOUT_MS: number = 60000;

/** Human-readable text for a rejected RPC / JS error (err.kind is the contract). */
export function rpcErrorMessage(err: Object | null | undefined, fallback: string): string {
  if (err instanceof RpcError) {
    const rpc: RpcError = err as RpcError;
    if (rpc.kind !== '' && rpc.message !== '') {
      return rpc.kind + ': ' + rpc.message;
    }
    if (rpc.message !== '') {
      return rpc.message;
    }
    return rpc.kind !== '' ? rpc.kind : fallback;
  }
  if (err instanceof Error) {
    const e: Error = err as Error;
    return e.message !== '' ? e.message : fallback;
  }
  return fallback;
}

export class ProxyApi {
  private static instance: ProxyApi | null = null;

  static get(): ProxyApi {
    if (ProxyApi.instance === null) {
      ProxyApi.instance = new ProxyApi();
    }
    return ProxyApi.instance;
  }

  private core(): ConcordCore {
    return ConcordCore.get();
  }

  /**
   * proxy.select {group, proxy} → {changed}. `proxy` = '' clears the pick of a
   * computed group (URLTest/Fallback); throws RpcError otherwise.
   */
  async select(group: string, proxy: string): Promise<boolean> {
    const params = new Params().set('group', group).set('proxy', proxy).build();
    const result = await this.core().request('proxy.select', params, SELECT_TIMEOUT_MS);
    const rec = asRecord(result);
    const changed = rec !== null && rec['changed'] === true;
    // Persist the accepted pick before any refresh so a VPN-extension restart
    // (fresh process/core, startup apply reads profiles_meta.json) reapplies it
    // instead of the stale snapshot from the last config.apply.
    ProfilesState.ensure().recordSelection(group, proxy);
    // proxy.select is not reflected in the cached config.general snapshot
    // until it is updated. Apply the accepted pick locally so both copies of
    // currentSelection() send it on the next config.apply without an extra
    // config.general RPC; only seed from the core when no snapshot exists.
    // A rejected select threw above and leaves the cache untouched.
    const store: AppStore = AppStore.get();
    if (store.general === null) {
      try {
        await store.refreshGeneral();
      } catch (err) {
        // The selection is already accepted; keep the last snapshot until the
        // next refresh succeeds.
      }
    } else {
      store.recordLocalSelection(group, proxy);
    }
    return changed;
  }

  /** proxy.definition {name} → the raw proxy config (null when not_found). */
  async definition(name: string): Promise<Object | null> {
    try {
      const params = new Params().set('name', name).build();
      const result = await this.core().request('proxy.definition', params, DEFINITION_TIMEOUT_MS);
      const rec = asRecord(result);
      if (rec === null) {
        return null;
      }
      const proxy: Object | undefined = rec['proxy'];
      return proxy !== undefined && proxy !== null ? proxy : null;
    } catch (err) {
      if (err instanceof RpcError && (err as RpcError).kind === 'not_found') {
        return null;
      }
      throw err as Error;
    }
  }

  /** proxy.states {names?} → ProxyState[] (absent names = every name proxy.groups lists). */
  async states(names?: string[]): Promise<ProxyState[]> {
    const p = new Params();
    if (names !== undefined && names.length > 0) {
      p.set('names', names);
    }
    const result = await this.core().request('proxy.states', p.build(), STATES_TIMEOUT_MS);
    return parseProxyStates(result);
  }

  /** proxy.groups (unary snapshot) → ProxyGroups. */
  async groups(): Promise<ProxyGroups> {
    try {
      const result = await this.core().request('proxy.groups', null, STATES_TIMEOUT_MS);
      return parseProxyGroups(result);
    } catch (err) {
      return emptyProxyGroups();
    }
  }

  /**
   * delay.test {proxy, url?, timeout?, expected?} → DelayResult
   * (value: ms when positive, -1 timeout, -2 failure).
   */
  async delayTest(proxy: string, url: string, timeout: number, expected?: string): Promise<DelayResult | null> {
    const p = new Params().set('proxy', proxy).set('timeout', timeout);
    if (url !== '') {
      p.set('url', url);
    }
    if (expected !== undefined && expected !== '') {
      p.set('expected', expected);
    }
    const result = await this.core().request('delay.test', p.build(), timeout + 5000);
    return parseDelayResult(result);
  }

  /**
   * delay.run {proxies, url?, timeout?, concurrency?, expected?} — opens the
   * batch stream on ConcordCore's registry (one active `delayRun` watch; a new
   * call replaces the previous one). Results arrive on `ConcordCore.onDelayRun`
   * as DelayRunEvent {type:'result', name, url, value} … {type:'done'}.
   */
  async startDelayRun(proxies: string[], url: string, timeout: number, expected: string,
    concurrency?: number): Promise<boolean> {
    const u: string | undefined = url !== '' ? url : undefined;
    const e: string | undefined = expected !== '' ? expected : undefined;
    return await this.core().watchDelayRun(proxies, u, timeout, concurrency, e);
  }

  /** Ends the delay.run stream (sends `$/cancel` through unwatch). */
  stopDelayRun(): void {
    this.core().unwatch('delayRun');
  }

  // ---- providers ----------------------------------------------------------

  /** provider.list → ProviderInfo[] (proxy + rule providers). */
  async listProviders(): Promise<ProviderInfo[]> {
    const result = await this.core().request('provider.list', null, PROVIDER_TIMEOUT_MS);
    return parseProviderList(result);
  }

  /** provider.get {name} → ProviderInfo (throws RpcError kind 'not_found'). */
  async getProvider(name: string): Promise<ProviderInfo | null> {
    const params = new Params().set('name', name).build();
    const result = await this.core().request('provider.get', params, PROVIDER_TIMEOUT_MS);
    return parseProviderInfo(result);
  }

  /** provider.update {name}: re-downloads the provider and reloads its nodes. */
  async updateProvider(name: string): Promise<void> {
    const params = new Params().set('name', name).build();
    await this.core().request('provider.update', params, PROVIDER_TIMEOUT_MS);
  }

  /** Attempt every provider and retain errors for the list's summary. */
  async updateProviders(providers: ProviderInfo[]): Promise<string[]> {
    const failures: string[] = [];
    await Promise.all(providers.map(async (provider: ProviderInfo): Promise<void> => {
      try {
        await this.updateProvider(provider.name);
      } catch (err) {
        failures.push(provider.name + ': ' + rpcErrorMessage(err, 'provider.update failed'));
      }
    }));
    return failures;
  }

  /** provider.healthCheck {name}: tests every node of a proxy provider. */
  async healthCheckProvider(name: string): Promise<void> {
    const params = new Params().set('name', name).build();
    await this.core().request('provider.healthCheck', params, PROVIDER_TIMEOUT_MS);
  }

  /** provider.sideLoad {name, data}: replaces a provider's content with text. */
  async sideLoadProvider(name: string, data: string): Promise<void> {
    const params = new Params().set('name', name).set('data', data).build();
    await this.core().request('provider.sideLoad', params, PROVIDER_TIMEOUT_MS);
  }
}
