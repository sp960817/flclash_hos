/**
 * Bottom sheets for the Proxies page:
 *  - ProxiesStyleSheet — the FlClash v0.9.7 style menu (views/proxies/proxies.dart
 *    `_buildMenuItems`): type (tab/list), sort (default/delay/name), layout
 *    (loose/standard/tight), card size (loose/standard/compact), icon style
 *    (filled/plain/hidden, list only), hide timed-out proxies.
 *  - ProxyDefinitionSheet — `proxy.definition {name}` result (raw proxy config).
 *  - ProvidersSheet — providers list/detail inside a sheet (the same
 *    ProvidersPanel the `proxies_providers` sub-page renders).
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { ProxiesState, ensureProxiesState } from '../../services/state/ProxiesState';
import { ProxiesStyleProps, cloneProxiesStyle, defaultProxiesStyle } from '../../services/models/ProxyModels';
import { BottomSheet } from '../common/Sheet';
import { SegmentedControl } from '../common/SegmentedControl';
import { SwitchRow } from '../common/SwitchRow';
import { ProvidersPanel } from './ProvidersPanel';

@Component
export struct ProxiesStyleSheet {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Link visible: boolean;
  @State style: ProxiesStyleProps = defaultProxiesStyle();
  private store: AppStore = AppStore.get();
  private ps: ProxiesState = ensureProxiesState();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.sync();
    this.unsub = this.store.subscribe(() => {
      this.sync();
    }, ['proxies']);
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private sync(): void {
    const s: ProxiesStyleProps = this.ps.style;
    const c: ProxiesStyleProps = this.style;
    if (c.type !== s.type || c.sortType !== s.sortType || c.layout !== s.layout ||
      c.iconStyle !== s.iconStyle || c.cardType !== s.cardType ||
      c.hideTimeoutProxies !== s.hideTimeoutProxies) {
      this.style = cloneProxiesStyle(s);
    }
  }

  private typeLabels(): string[] {
    return [Strings.t(K.tab), Strings.t(K.list)];
  }

  private sortLabels(): string[] {
    return [Strings.t(K.defaultText), Strings.t(K.delay), Strings.t(K.nameKey)];
  }

  private layoutLabels(): string[] {
    return [Strings.t(K.loose), Strings.t(K.standard), Strings.t(K.tight)];
  }

  private cardLabels(): string[] {
    return [Strings.t(K.loose), Strings.t(K.standard), Strings.t(K.compact)];
  }

  private iconLabels(): string[] {
    return [Strings.t(K.iconStyleFilled), Strings.t(K.iconStylePlain), Strings.t(K.iconStyleHidden)];
  }

  @Builder
  groupTitle(text: string) {
    Text(text)
      .fontSize(this.theme.scaled(12))
      .fontWeight(FontWeight.Medium)
      .fontColor(this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .width('100%')
      .padding({ top: 14, bottom: 6 })
  }

  build() {
    BottomSheet({ visible: $visible, title: Strings.t(K.style), maxHeightRatio: 0.86 }) {
      Column() {
        this.groupTitle(Strings.t(K.style))
        SegmentedControl({
          options: this.typeLabels(),
          values: ['tab', 'list'],
          selected: this.style.type,
          onSelect: (value: string) => {
            this.ps.setType(value);
          }
        })

        this.groupTitle(Strings.t(K.sort))
        SegmentedControl({
          options: this.sortLabels(),
          values: ['none', 'delay', 'name'],
          selected: this.style.sortType,
          onSelect: (value: string) => {
            this.ps.setSortType(value);
          }
        })

        this.groupTitle(Strings.t(K.layout))
        SegmentedControl({
          options: this.layoutLabels(),
          values: ['loose', 'standard', 'tight'],
          selected: this.style.layout,
          onSelect: (value: string) => {
            this.ps.setLayout(value);
          }
        })

        this.groupTitle(Strings.t(K.size))
        SegmentedControl({
          options: this.cardLabels(),
          values: ['loose', 'standard', 'compact'],
          selected: this.style.cardType,
          onSelect: (value: string) => {
            this.ps.setCardType(value);
          }
        })

        if (this.style.type === 'list') {
          this.groupTitle(Strings.t(K.iconStyle))
          SegmentedControl({
            options: this.iconLabels(),
            values: ['filled', 'plain', 'hidden'],
            selected: this.style.iconStyle,
            onSelect: (value: string) => {
              this.ps.setIconStyle(value);
            }
          })
        }

        SwitchRow({
          title: Strings.t(K.hideTimeoutProxies),
          isOn: this.style.hideTimeoutProxies,
          onToggle: (value: boolean) => {
            this.ps.setHideTimeoutProxies(value);
          }
        })
      }
      .width('100%')
    }
  }
}

@Component
export struct ProxyDefinitionSheet {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Link visible: boolean;
  @Prop name: string = '';
  @Prop body: string = '';
  @Prop loading: boolean = false;

  build() {
    BottomSheet({ visible: $visible, title: this.name, maxHeightRatio: 0.86 }) {
      Column({ space: 8 }) {
        if (this.loading) {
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
        } else if (this.body === '') {
          Text(Strings.t(K.noData))
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
        } else {
          Text(this.body)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily('monospace')
            .lineHeight(this.theme.scaled(18))
            .copyOption(CopyOptions.LocalDevice)
            .width('100%')
            .padding(14)
            .borderRadius(16)
            .backgroundColor(this.theme.colors.surfaceContainer)
        }
      }
      .width('100%')
    }
  }
}

@Component
export struct ProvidersSheet {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Link visible: boolean;

  build() {
    BottomSheet({ visible: $visible, title: Strings.t(K.providers), maxHeightRatio: 0.86 }) {
      ProvidersPanel()
    }
  }
}
