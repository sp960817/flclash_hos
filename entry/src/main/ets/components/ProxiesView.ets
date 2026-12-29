/**
 * Proxies tab — WS4 parity rewrite of FlClash v0.9.7 `views/proxies/*`.
 *
 *   header: title · search toggle · delay test (tab mode only) · providers · style menu
 *   search: node / group name filter (shared by both views)
 *   body:   tab view (group tabs + node grid) or list view (unfoldable groups)
 *           per ProxiesStyleProps.type; empty states for no core / no config
 *   sheets: style menu (ProxiesStyleSheet), proxy.definition
 *           (ProxyDefinitionSheet), providers (ProvidersSheet)
 *
 * Live state comes from ProxiesState (FeatureState 'proxies'): proxy.watch
 * snapshot + ProxyDelta via ConcordCore.onProxies, proxy.select, proxy.states,
 * delay.test. Providers use `provider.*`.
 */
import { ThemeManager, ThemeSnapshot } from '../services/ThemeManager';
import { Strings, K } from '../services/Strings';
import { AppStore } from '../services/AppStore';
import { ProxyGroup } from '../services/Models';
import { ProxyApi, rpcErrorMessage } from '../services/ProxyApi';
import { ProxiesState, ensureProxiesState } from '../services/state/ProxiesState';
import {
  ProxiesStyleProps,
  cloneProxiesStyle,
  defaultProxiesStyle,
  definitionText
} from '../services/models/ProxyModels';
import { EmptyState } from './common/EmptyState';
import { SearchField } from './common/SearchField';
import { HeaderAction } from './common/HeaderAction';
import { ProxiesTabView } from './proxies/ProxiesTabView';
import { ProxiesListView } from './proxies/ProxiesListView';
import { ProxiesStyleSheet, ProxyDefinitionSheet, ProvidersSheet } from './proxies/ProxiesSheets';

@Component
export struct ProxiesView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State groups: ProxyGroup[] = [];
  @State style: ProxiesStyleProps = defaultProxiesStyle();
  @State connected: boolean = false;
  @State searchOpen: boolean = false;
  @State searchText: string = '';
  @State message: string = '';
  @State delayRunning: boolean = false;
  @State styleSheetVisible: boolean = false;
  @State providersVisible: boolean = false;
  @State definitionVisible: boolean = false;
  @State definitionName: string = '';
  @State definitionBody: string = '';
  @State definitionLoading: boolean = false;
  private store: AppStore = AppStore.get();
  private ps: ProxiesState = ensureProxiesState();
  private unsub: (() => void) | null = null;
  private revision: number = -1;
  private mounted: boolean = false;
  @State areaVisible: boolean = false;

  aboutToAppear(): void {
    this.mounted = true;
    this.updateVisibility();
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.areaVisible = false;
    this.updateVisibility();
  }

  /** Tabs keep inactive children mounted; stop syncing while hidden. */
  private updateVisibility(): void {
    if (this.mounted && this.areaVisible) {
      if (this.unsub === null) {
        this.unsub = this.store.subscribe(() => {
          this.sync();
        }, ['proxies', 'core']);
      }
      this.sync();
      return;
    }
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private sync(): void {
    const s: ProxiesState = this.ps;
    if (this.connected !== s.connected) {
      this.connected = s.connected;
    }
    if (this.delayRunning !== s.delayRunning) {
      this.delayRunning = s.delayRunning;
    }
    if (this.searchText !== s.searchText) {
      this.searchText = s.searchText;
    }
    if (this.revision !== s.revision) {
      this.revision = s.revision;
      this.groups = s.groups.slice();
      this.style = cloneProxiesStyle(s.style);
      this.message = s.lastMessage;
    }
  }

  private toggleSearch(): void {
    this.searchOpen = !this.searchOpen;
    if (!this.searchOpen && this.searchText !== '') {
      this.searchText = '';
      this.ps.setSearchText('');
    }
  }

  private async openDefinition(name: string): Promise<void> {
    this.definitionName = name;
    this.definitionBody = '';
    this.definitionLoading = true;
    this.definitionVisible = true;
    try {
      const def: Object | null = await ProxyApi.get().definition(name);
      this.definitionBody = def === null ? Strings.t(K.noData) : definitionText(def);
    } catch (err) {
      this.definitionBody = rpcErrorMessage(err, 'proxy.definition failed');
    }
    this.definitionLoading = false;
  }

  @Builder
  header() {
    Row({ space: 8 }) {
      Text(Strings.t(K.proxies))
        .fontSize(this.theme.scaled(28))
        .fontWeight(700)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .letterSpacing(-0.4)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)

      HeaderAction({
        symbol: this.searchOpen ? $r('sys.symbol.xmark') : $r('sys.symbol.magnifyingglass'),
        label: Strings.t(K.search),
        tone: this.searchOpen ? 'accent' : 'tonal',
        buttonSize: 40,
        onTap: () => {
          this.toggleSearch();
        }
      })
      // Official mobile app bar shows no delay action in list mode: each group
      // header owns its delay test there. In tab mode this tests the active
      // group (pull-to-refresh does the same).
      if (this.style.type === 'tab') {
        HeaderAction({
          symbol: $r('sys.symbol.bolt'),
          label: Strings.t(K.delayTest),
          tone: 'accent',
          busy: this.delayRunning,
          buttonSize: 40,
          onTap: () => {
            if (this.delayRunning) {
              return;
            }
            this.ps.testGroup(this.ps.activeGroup);
          }
        })
      }
      HeaderAction({
        symbol: $r('sys.symbol.externaldrive'),
        label: Strings.t(K.providers),
        tone: 'tonal',
        buttonSize: 40,
        onTap: () => {
          this.providersVisible = true;
        }
      })
      HeaderAction({
        symbol: $r('sys.symbol.line_3_horizontal'),
        label: Strings.t(K.style),
        tone: 'tonal',
        buttonSize: 40,
        onTap: () => {
          this.styleSheetVisible = true;
        }
      })
    }
    .width('100%')
    .padding({ left: 18, right: 12, top: 10, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Stack() {
      Column() {
        this.header()

        if (this.searchOpen) {
          SearchField({
            text: this.searchText,
            placeholder: Strings.t(K.search) + ' ' + Strings.t(K.proxies),
            onTextChange: (value: string) => {
              this.searchText = value;
              this.ps.setSearchText(value);
            }
          })
            .margin({ left: 16, right: 16, top: 2, bottom: 6 })
        }

        if (this.message !== '') {
          Text(this.message)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 18, right: 18, top: 2, bottom: 4 })
        }

        if (this.groups.length === 0) {
          if (this.connected) {
            EmptyState({
              title: Strings.t(K.proxies),
              description: Strings.t(K.nullTip, [Strings.t(K.proxies)])
            })
          } else {
            EmptyState({
              title: Strings.t(K.coreDisconnected),
              description: Strings.t(K.proxyGroupsAfterStart)
            })
          }
        } else if (this.style.type === 'tab') {
          Column() {
            ProxiesTabView({
              visible: this.areaVisible,
              onDefinition: (name: string) => {
                this.openDefinition(name);
              }
            })
          }
          .width('100%')
          .layoutWeight(1)
        } else {
          Column() {
            ProxiesListView({
              visible: this.areaVisible,
              onDefinition: (name: string) => {
                this.openDefinition(name);
              }
            })
          }
          .width('100%')
          .layoutWeight(1)
        }
      }
      .width('100%')
      .height('100%')

      ProxiesStyleSheet({ visible: $styleSheetVisible })
      ProvidersSheet({ visible: $providersVisible })
      ProxyDefinitionSheet({
        visible: $definitionVisible,
        name: this.definitionName,
        body: this.definitionBody,
        loading: this.definitionLoading
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
    .onVisibleAreaChange([0], (visible: boolean, ratio: number) => {
      if (this.mounted) {
        this.areaVisible = visible && ratio > 0;
        this.updateVisibility();
      }
    })
  }
}
