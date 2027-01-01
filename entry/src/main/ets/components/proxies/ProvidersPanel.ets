/**
 * Providers panel — FlClash v0.9.7 `views/proxies/providers.dart`
 * (ExternalProvidersSliver / ProviderItem) on the concord `provider.*` API:
 *
 *   provider.list                        → rows (name, type, count, updatedAt)
 *   provider.get {name}                  → fresh ProviderInfo for the detail
 *   provider.update {name}               → re-download + reload the provider
 *   provider.healthCheck {name}          → test every node of a proxy provider
 *   provider.sideLoad {name, data}       → replace the provider text from the UI
 *
 * Proxy providers list their nodes from the live proxy.watch state
 * (NodeInfo.provider === name) with per-node delay test + latency. Rule
 * providers show count/behavior/format instead.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { NodeInfo } from '../../services/Models';
import { ProxyApi, rpcErrorMessage } from '../../services/ProxyApi';
import { ProxiesState, ensureProxiesState } from '../../services/state/ProxiesState';
import {
  ProviderInfo,
  delayKind,
  formatBytesShort,
  isProxyProvider,
  nodeTypeInitials
} from '../../services/models/ProxyModels';
import { ActionButton } from '../common/ActionButton';
import { EmptyState } from '../common/EmptyState';

function pad2(n: number): string {
  return n < 10 ? '0' + n.toString() : n.toString();
}

/** #RRGGBB → #AARRGGBB with the supplied alpha byte; returns input on other shapes. */
function alphaHex(hex: string, alpha: string): string {
  if (hex.length === 7 && hex.charAt(0) === '#') {
    return '#' + alpha + hex.substring(1);
  }
  return hex;
}

function formatUpdatedAt(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const d: Date = new Date(ms);
  return pad2(d.getMonth() + 1) + '-' + pad2(d.getDate()) + ' ' + pad2(d.getHours()) + ':' + pad2(d.getMinutes());
}

/** One node row of a proxy provider (latency badge + tap to delay.test). */
@Component
export struct ProviderNodeRow {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop name: string = '';
  @Prop nodeType: string = '';
  @Prop delay: number = 0;
  @Prop hasDelay: boolean = false;
  @Prop testing: boolean = false;
  private ps: ProxiesState = ensureProxiesState();

  private delayText(): string {
    if (!this.hasDelay) {
      return '--';
    }
    if (this.delay === -1) {
      return Strings.t(K.timeout);
    }
    if (this.delay < 0) {
      return Strings.t(K.delayFailed);
    }
    return this.delay.toString() + ' ms';
  }

  private delayColor(): string {
    const kind: string = delayKind(this.hasDelay ? this.delay : undefined);
    if (kind === 'good') {
      return this.theme.colors.success;
    }
    if (kind === 'warn') {
      return this.theme.colors.warning;
    }
    if (kind === 'fail') {
      return this.theme.colors.error;
    }
    return this.theme.colors.onSurfaceVariant;
  }

  build() {
    Row({ space: 10 }) {
      Text(nodeTypeInitials(this.nodeType))
        .fontSize(this.theme.scaled(10))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onPrimaryContainer)
        .fontFamily(this.theme.fontFamily)
        .textAlign(TextAlign.Center)
        .width(26)
        .height(26)
        .borderRadius(8)
        .backgroundColor(this.theme.colors.primaryContainer)
      Column({ space: 1 }) {
        Text(this.name)
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.nodeType)
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Row() {
        if (this.testing) {
          LoadingProgress()
            .width(13)
            .height(13)
            .color(this.theme.colors.primary)
        } else if (this.hasDelay) {
          Text(this.delayText())
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.delayColor())
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
        } else {
          Image($r('app.media.ic_bolt'))
            .width(15)
            .height(15)
            .fillColor(this.theme.colors.onSurfaceVariant)
            .opacity(0.6)
            .objectFit(ImageFit.Contain)
        }
      }
      .height(20)
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.ps.testNode(this.name);
      })
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }
}

@Component
export struct ProvidersPanel {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State providers: ProviderInfo[] = [];
  @State loading: boolean = false;
  @State connected: boolean = false;
  @State message: string = '';
  @State detailName: string = '';
  @State detail: ProviderInfo | null = null;
  @State detailLoading: boolean = false;
  @State busy: string = '';
  @State showSideLoad: boolean = false;
  @State sideLoadText: string = '';
  @State info: string = '';
  @State rev: number = 0;
  private store: AppStore = AppStore.get();
  private ps: ProxiesState = ensureProxiesState();
  private listRequest: number = 0;
  private detailRequest: number = 0;
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.rev = this.ps.revision;
    this.unsub = this.store.subscribe(() => {
      if (this.connected !== this.store.core.isConnected()) {
        this.closeDetail();
        this.refresh();
      }
      if (this.rev !== this.ps.revision) {
        this.rev = this.ps.revision;
      }
    }, ['proxies', 'core']);
    this.refresh();
  }

  aboutToDisappear(): void {
    this.listRequest++;
    this.detailRequest++;
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private async refresh(update: boolean = false): Promise<void> {
    this.listRequest++;
    const request = this.listRequest;
    this.connected = this.store.core.isConnected();
    this.message = '';
    if (!this.connected) {
      this.providers = [];
      this.loading = false;
      return;
    }
    this.loading = true;
    let failures: string[] = [];
    try {
      if (update) {
        failures = await ProxyApi.get().updateProviders(this.providers);
        if (request !== this.listRequest) {
          return;
        }
      }
      const providers = await ProxyApi.get().listProviders();
      if (request === this.listRequest) {
        this.providers = providers;
      }
    } catch (err) {
      failures.push(rpcErrorMessage(err, 'provider.list failed'));
    }
    if (request === this.listRequest) {
      this.message = failures.join('\n');
      this.loading = false;
    }
  }

  private async openDetail(name: string): Promise<void> {
    if (this.loading || this.busy !== '') {
      return;
    }
    this.detailRequest++;
    const request = this.detailRequest;
    this.detailName = name;
    this.detail = null;
    this.message = '';
    this.info = '';
    this.showSideLoad = false;
    this.sideLoadText = '';
    this.detailLoading = true;
    try {
      const detail = await ProxyApi.get().getProvider(name);
      if (request !== this.detailRequest) {
        return;
      }
      this.detail = detail;
    } catch (err) {
      if (request !== this.detailRequest) {
        return;
      }
      this.message = rpcErrorMessage(err, 'provider.get failed');
    }
    this.detailLoading = false;
  }

  private closeDetail(): void {
    this.detailRequest++;
    this.detailName = '';
    this.detail = null;
    this.info = '';
    this.showSideLoad = false;
  }

  private async doUpdate(): Promise<void> {
    if (this.busy !== '' || this.detailName === '') {
      return;
    }
    this.busy = 'update';
    this.message = '';
    this.info = '';
    try {
      await ProxyApi.get().updateProvider(this.detailName);
      await this.reloadDetail();
      await this.refresh();
      this.info = Strings.t(K.done);
    } catch (err) {
      this.message = rpcErrorMessage(err, 'provider.update failed');
    }
    this.busy = '';
  }

  private async doHealthCheck(): Promise<void> {
    if (this.busy !== '' || this.detailName === '') {
      return;
    }
    this.busy = 'health';
    this.message = '';
    this.info = '';
    try {
      const nodes = this.ps.nodesOfProvider(this.detailName);
      for (const node of nodes) {
        if (!node.unavailable) {
          await this.ps.testNode(node.name);
        }
      }
      await this.ps.refreshStates();
      await this.reloadDetail();
      this.info = Strings.t(K.done);
    } catch (err) {
      this.message = rpcErrorMessage(err, 'delay.test failed');
    }
    this.busy = '';
  }

  private async doSideLoad(): Promise<void> {
    if (this.busy !== '' || this.detailName === '' || this.sideLoadText.trim() === '') {
      return;
    }
    this.busy = 'sideload';
    this.message = '';
    this.info = '';
    try {
      await ProxyApi.get().sideLoadProvider(this.detailName, this.sideLoadText);
      this.showSideLoad = false;
      this.sideLoadText = '';
      await this.reloadDetail();
      await this.refresh();
      this.info = Strings.t(K.done);
    } catch (err) {
      this.message = rpcErrorMessage(err, 'provider.sideLoad failed');
    }
    this.busy = '';
  }

  private async reloadDetail(): Promise<void> {
    if (this.detailName === '') {
      return;
    }
    try {
      const fresh: ProviderInfo | null = await ProxyApi.get().getProvider(this.detailName);
      if (fresh !== null) {
        this.detail = fresh;
      }
    } catch (err) {
      // keep the previous detail; the action already reported any error
    }
  }

  private busyText(): string {
    if (this.busy === 'update') {
      return Strings.t(K.update) + '…';
    }
    if (this.busy === 'health') {
      return Strings.t(K.delayTest) + '…';
    }
    if (this.busy === 'sideload') {
      return Strings.t(K.upload) + '…';
    }
    return '';
  }

  private countText(p: ProviderInfo): string {
    if (isProxyProvider(p)) {
      return Strings.t(K.proxiesCount, [p.count, p.count.toString()]);
    }
    return Strings.t(K.rulesCount, [p.count, p.count.toString()]);
  }

  private typeLabel(p: ProviderInfo): string {
    return isProxyProvider(p) ? Strings.t(K.proxies) : Strings.t(K.rules);
  }

  private hasTraffic(p: ProviderInfo): boolean {
    return p.hasSubscriptionInfo && p.total > 0;
  }

  private trafficText(p: ProviderInfo): string {
    return formatBytesShort(p.upload + p.download) + ' / ' + formatBytesShort(p.total);
  }

  private trafficPercent(p: ProviderInfo): string {
    const used: number = p.upload + p.download;
    const ratio: number = used > 0 && p.total > 0 ? Math.min(1, used / p.total) : 0;
    return (ratio * 100).toFixed(1) + '%';
  }

  private detailNow(): ProviderInfo {
    return this.detail as ProviderInfo;
  }

  // ---- rev-bound getters for provider nodes (tie them to ProxiesState) ----

  private providerNodes(name: string): NodeInfo[] {
    return this.rev >= 0 ? this.ps.nodesOfProvider(name) : [];
  }

  private delayOf(name: string): number {
    return this.rev >= 0 ? this.ps.delayOf(name) : 0;
  }

  private hasDelay(name: string): boolean {
    return this.rev >= 0 ? this.ps.hasDelay(name) : false;
  }

  private isTesting(name: string): boolean {
    return this.rev >= 0 ? this.ps.isTesting(name) : false;
  }

  @Builder
  listView() {
    Column({ space: 8 }) {
      if (this.message !== '') {
        Text(this.message)
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.error)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      }
      if (!this.connected) {
        EmptyState({
          title: Strings.t(K.coreDisconnected),
          description: Strings.t(K.proxyGroupsAfterStart)
        })
      } else {
        Row({ space: 8 }) {
          Text(Strings.t(K.providers))
            .fontSize(this.theme.scaled(14))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .layoutWeight(1)
          Row() {
            if (this.loading) {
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
          .width(36)
          .height(36)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .borderRadius(18)
          .backgroundColor(this.theme.colors.primaryContainer)
          .accessibilityText(Strings.t(K.update))
          .onClick(() => {
            if (!this.loading && this.busy === '') {
              this.refresh(true);
            }
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.providers.length === 0 && !this.loading) {
          Text(Strings.t(K.noData))
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ top: 12, bottom: 12 })
        }
        ForEach(this.providers, (p: ProviderInfo) => {
          Row({ space: 10 }) {
            Column({ space: 4 }) {
              Row({ space: 6 }) {
                Text(p.name)
                  .fontSize(this.theme.scaled(15))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                Row() {
                  Text(p.count.toString())
                    .fontSize(this.theme.scaled(11))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.theme.colors.primary)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                }
                .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                .borderRadius(8)
                .backgroundColor(alphaHex(this.theme.colors.primary, '26'))
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              if (this.hasTraffic(p)) {
                Column({ space: 5 }) {
                  Text(this.trafficText(p))
                    .fontSize(this.theme.scaled(12))
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  Stack({ alignContent: Alignment.Start }) {
                    Row()
                      .width('100%')
                      .height(4)
                      .borderRadius(2)
                      .backgroundColor(alphaHex(this.theme.colors.primary, '26'))
                    Row()
                      .width(this.trafficPercent(p))
                      .height(4)
                      .borderRadius(2)
                      .backgroundColor(this.theme.colors.primary)
                  }
                  .width('100%')
                  .height(4)
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
              } else {
                Text(this.countText(p))
                  .fontSize(this.theme.scaled(12))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (p.updatedAt > 0) {
              Text(formatUpdatedAt(p.updatedAt))
                .fontSize(this.theme.scaled(11))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
            }
            Image($r('app.media.ic_chevron_right'))
              .width(18)
              .height(18)
              .fillColor(this.theme.colors.outline)
              .objectFit(ImageFit.Contain)
          }
          .width('100%')
          .padding({ left: 14, right: 12, top: 12, bottom: 12 })
          .borderRadius(16)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.openDetail(p.name);
          })
        }, (p: ProviderInfo) => p.raw)
      }
    }
    .width('100%')
  }

  @Builder
  detailView() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Row() {
          Image($r('app.media.ic_arrow_back'))
            .width(20)
            .height(20)
            .fillColor(this.theme.colors.onSurface)
            .objectFit(ImageFit.Contain)
        }
        .width(36)
        .height(36)
        .justifyContent(FlexAlign.Center)
        .alignItems(VerticalAlign.Center)
        .borderRadius(18)
        .backgroundColor(this.theme.colors.surfaceContainer)
        .onClick(() => {
          this.closeDetail();
        })
        Text(this.detailName)
          .fontSize(this.theme.scaled(17))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.busyText() !== '') {
          LoadingProgress()
            .width(18)
            .height(18)
            .color(this.theme.colors.primary)
          Text(this.busyText())
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.message !== '') {
        Text(this.message)
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.error)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      }

      if (this.detailLoading) {
        Row({ space: 8 }) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color(this.theme.colors.primary)
          Text(Strings.t(K.loading))
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .width('100%')
        .padding({ top: 8, bottom: 8 })
      } else if (this.detail !== null) {
        // ---- info card ----
        Column({ space: 6 }) {
          Row() {
            Text(this.typeLabel(this.detailNow()) + (this.detailNow().vehicleType !== ''
              ? ' · ' + this.detailNow().vehicleType
              : ''))
              .fontSize(this.theme.scaled(14))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .layoutWeight(1)
            Text(this.countText(this.detailNow()))
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (this.hasTraffic(this.detailNow())) {
            Column({ space: 6 }) {
              Text(this.trafficText(this.detailNow()))
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .width('100%')
              Stack({ alignContent: Alignment.Start }) {
                Row()
                  .width('100%')
                  .height(4)
                  .borderRadius(2)
                  .backgroundColor(alphaHex(this.theme.colors.primary, '26'))
                Row()
                  .width(this.trafficPercent(this.detailNow()))
                  .height(4)
                  .borderRadius(2)
                  .backgroundColor(this.theme.colors.primary)
              }
              .width('100%')
              .height(4)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          if (this.detailNow().updatedAt > 0) {
            Text(Strings.t(K.update) + ': ' + formatUpdatedAt(this.detailNow().updatedAt))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
          }
          if (this.detailNow().testUrl !== '') {
            Text(Strings.t(K.testUrl) + ': ' + this.detailNow().testUrl)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          if (!isProxyProvider(this.detailNow()) && this.detailNow().behavior !== '') {
            Text(this.detailNow().behavior + ' · ' + this.detailNow().format)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
          }
          if (this.detailNow().path !== '') {
            Text(this.detailNow().path)
              .fontSize(this.theme.scaled(11))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
        }
        .width('100%')
        .padding(14)
        .borderRadius(16)
        .backgroundColor(this.theme.colors.surfaceContainer)
        .alignItems(HorizontalAlign.Start)

        // ---- actions: update / healthCheck / sideLoad ----
        Row({ space: 8 }) {
          ActionButton({
            label: Strings.t(K.update),
            variant: 'tonal',
            isEnabled: this.busy === '',
            onTap: () => {
              this.doUpdate();
            }
          })
          if (isProxyProvider(this.detailNow())) {
            ActionButton({
              label: Strings.t(K.delayTest),
              variant: 'tonal',
              isEnabled: this.busy === '',
              onTap: () => {
                this.doHealthCheck();
              }
            })
          }
          ActionButton({
            label: Strings.t(K.upload),
            variant: 'outlined',
            isEnabled: this.busy === '',
            onTap: () => {
              this.showSideLoad = !this.showSideLoad;
            }
          })
        }
        .width('100%')

        if (this.showSideLoad) {
          Column({ space: 6 }) {
            TextArea({
              text: this.sideLoadText,
              placeholder: Strings.t(K.upload) + ' (' + Strings.t(K.providers) + ')'
            })
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurface)
              .backgroundColor(this.theme.colors.surfaceContainer)
              .borderRadius(12)
              .height(140)
              .width('100%')
              .onChange((value: string) => {
                this.sideLoadText = value;
              })
            ActionButton({
              label: Strings.t(K.upload),
              variant: 'filled',
              isEnabled: this.busy === '' && this.sideLoadText.trim() !== '',
              onTap: () => {
                this.doSideLoad();
              }
            })
          }
          .width('100%')
        }

        if (this.info !== '') {
          Text(this.info)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.success)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
        }

        // ---- nodes of a proxy provider (from the live proxy.watch state) ----
        if (isProxyProvider(this.detailNow())) {
          Text(Strings.t(K.nodes) + ' (' + this.providerNodes(this.detailName).length.toString() + ')')
            .fontSize(this.theme.scaled(14))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ top: 4 })
          if (this.providerNodes(this.detailName).length === 0) {
            Text(Strings.t(K.noData))
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
          }
          ForEach(this.providerNodes(this.detailName), (n: NodeInfo) => {
            ProviderNodeRow({
              name: n.name,
              nodeType: n.type,
              delay: this.delayOf(n.name),
              hasDelay: this.hasDelay(n.name),
              testing: this.isTesting(n.name)
            })
          }, (n: NodeInfo) => n.name)
        }
      }
    }
    .width('100%')
  }

  build() {
    Column() {
      if (this.detailName !== '') {
        this.detailView()
      } else {
        this.listView()
      }
    }
    .width('100%')
  }
}
