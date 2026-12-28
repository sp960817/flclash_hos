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

  aboutToAppear(): void {
    this.unsub = this.store.subscribe(() => {
      this.sync();
    });
    this.sync();
  }

  aboutToDisappear(): void {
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
  headerIcon(icon: Resource, onTap: () => void) {
    Row() {
      Image(icon)
        .width(20)
        .height(20)
        .fillColor(this.theme.colors.onSurfaceVariant)
        .objectFit(ImageFit.Contain)
    }
    .width(40)
    .height(40)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .borderRadius(20)
    .backgroundColor(this.theme.colors.surfaceContainer)
    .onClick(() => {
      onTap();
    })
  }

  /** Delay test action: compact tonal icon button (spinner while a batch runs). */
  @Builder
  delayButton() {
    Row() {
      if (this.delayRunning) {
        LoadingProgress()
          .width(18)
          .height(18)
          .color(this.theme.colors.primary)
      } else {
        Image($r('app.media.ic_bolt'))
          .width(18)
          .height(18)
          .fillColor(this.theme.colors.primary)
          .objectFit(ImageFit.Contain)
      }
    }
    .width(40)
    .height(40)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .borderRadius(20)
    .backgroundColor(this.theme.colors.primaryContainer)
    .accessibilityText(Strings.t(K.delayTest))
    .onClick(() => {
      if (this.delayRunning) {
        return;
      }
      if (this.style.type === 'tab') {
        this.ps.testGroup(this.ps.activeGroup);
      } else {
        this.ps.testAll();
      }
    })
  }

  @Builder
  header() {
    Row({ space: 8 }) {
      Text(Strings.t(K.proxies))
        .fontSize(this.theme.scaled(26))
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme.colors.onBackground)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)

      this.headerIcon($r('app.media.ic_search'), () => {
        this.toggleSearch();
      })
      // Official mobile app bar shows no delay action in list mode: each group
      // header owns its delay test there. In tab mode this tests the active
      // group (pull-to-refresh does the same).
      if (this.style.type === 'tab') {
        this.delayButton()
      }
      this.headerIcon($r('app.media.ic_resources'), () => {
        this.providersVisible = true;
      })
      this.headerIcon($r('app.media.ic_more'), () => {
        this.styleSheetVisible = true;
      })
    }
    .width('100%')
    .padding({ left: 18, right: 12, top: 10, bottom: 6 })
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
  }
}
