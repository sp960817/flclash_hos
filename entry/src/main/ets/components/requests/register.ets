/**
 * WS5 route registration — called by the integration thread from
 * pages/SubPages.ets (registerAppSubPages()):
 *
 *   import { registerWs5Pages } from '../components/requests/register';
 *   registerWs5Pages();
 *
 * Routes registered (same-id override is allowed, SubPageRegistry docs):
 *   'requests'           RequestsView (replaces the shell's built-in placeholder)
 *   'requests_memory'    core.stats {view:'detail'} page
 *   'connection_detail'  ConnectionDetail — SubPageArg.param = connection id
 *   'dns_query'          DnsDetail       — SubPageArg.param = domain to look up
 *   'exchange_detail'    ExchangeDetail  — SubPageArg.param = exchange id (decimal)
 */
import { AppStore } from '../../services/AppStore';
import { K } from '../../services/Strings';
import { SubPageArg, SubPageRegistry } from '../../services/SubPageRegistry';
import { RequestsState } from '../../services/state/RequestsState';
import { RequestsView } from './RequestsView';
import { MemoryDetailPage } from './MemoryDetailPage';
import { ConnectionDetail } from './ConnectionDetail';
import { DnsDetail } from './DnsDetail';
import { ExchangeDetail } from './ExchangeDetail';

@Builder
export function requestsPageBuilder(_arg: SubPageArg) {
  RequestsView()
}

@Builder
export function requestsMemoryPageBuilder(_arg: SubPageArg) {
  MemoryDetailPage()
}

/** Standalone connection detail route host (SubPageArg.param = connection id). */
@Component
struct ConnectionDetailRoute {
  @State rev: number = 0;
  param: string = '';
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    const state = RequestsState.get();
    state.retainPage();
    if (this.param !== '') {
      state.selectConnection(this.param);
    }
    this.unsub = AppStore.get().subscribe(() => {
      this.rev++;
    }, ['requests', 'core', 'route', 'events']);
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
    RequestsState.get().releasePage();
    RequestsState.get().clearConnectionSelection();
  }

  build() {
    ConnectionDetail({ rev: this.rev })
  }
}

/** Standalone DNS lookup route host (SubPageArg.param = domain). */
@Component
struct DnsQueryRoute {
  @State rev: number = 0;
  param: string = '';
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    RequestsState.get().retainPage();
    this.unsub = AppStore.get().subscribe(() => {
      this.rev++;
    }, ['requests', 'core', 'route', 'events']);
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
    RequestsState.get().releasePage();
  }

  build() {
    DnsDetail({
      rev: this.rev,
      entryId: -1,
      domain: this.param,
      onClose: () => {
      }
    })
  }
}

/** Standalone HTTP exchange route host (SubPageArg.param = exchange id). */
@Component
struct ExchangeDetailRoute {
  @State rev: number = 0;
  param: string = '';
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    RequestsState.get().retainPage();
    const id = Number(this.param);
    if (isFinite(id) && id > 0) {
      RequestsState.get().openExchange(id).catch(() => {
        // exchange overlay shows the error
      });
    }
    this.unsub = AppStore.get().subscribe(() => {
      this.rev++;
    }, ['requests', 'core', 'route', 'events']);
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
    RequestsState.get().releasePage();
    RequestsState.get().closeExchange();
  }

  build() {
    ExchangeDetail({ rev: this.rev })
  }
}

@Builder
export function connectionDetailPageBuilder(arg: SubPageArg) {
  ConnectionDetailRoute({ param: arg.param })
}

@Builder
export function dnsQueryPageBuilder(arg: SubPageArg) {
  DnsQueryRoute({ param: arg.param })
}

@Builder
export function exchangeDetailPageBuilder(arg: SubPageArg) {
  ExchangeDetailRoute({ param: arg.param })
}

/** Registers the WS5 routes (idempotent; re-registering an id replaces it). */
export function registerWs5Pages(): void {
  const reg: SubPageRegistry = SubPageRegistry.get();
  reg.registerRoute('requests', K.requests, wrapBuilder(requestsPageBuilder), $r('app.media.ic_requests'));
  reg.registerRoute('requests_memory', K.memoryInfo, wrapBuilder(requestsMemoryPageBuilder), $r('app.media.ic_requests'));
  reg.registerRoute('connection_detail', K.connectionInfo, wrapBuilder(connectionDetailPageBuilder), $r('app.media.ic_requests'));
  reg.registerRoute('dns_query', K.dnsQueries, wrapBuilder(dnsQueryPageBuilder), $r('app.media.ic_requests'));
  reg.registerRoute('exchange_detail', K.httpRequests, wrapBuilder(exchangeDetailPageBuilder), $r('app.media.ic_requests'));
}
