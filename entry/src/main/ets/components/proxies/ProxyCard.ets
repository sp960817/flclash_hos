/**
 * Proxy node card (FlClash v0.9.7 `views/proxies/card.dart`).
 *
 * Official layout: name (subheadline, up to 2 lines — 1 line for the compact
 * card type) with the selection badge on the right, then 8dp lower the node
 * type (footnote, onSurfaceVariant) and the latency control. The loose card
 * type stacks the type and latency left-aligned below the name instead of one
 * row.
 *
 *   selection badge  pinned → pin badge (tonal until the node is in use)
 *                    in use → primary check badge
 *   latency          testing spinner · colored delay text (delay_color.dart:
 *                    <0 error, <600 success, else warning) · tappable retest
 *                    glyph when no result is known yet
 *
 * Columns follow ProxiesLayout (loose/standard/tight) via
 * `proxyCardGridWidth`; ProxyCardType only changes the card's content height.
 * There is no node icon tile in FlClash: icons are group icons only.
 *
 * Gestures: tap = proxy.select, tap on the latency = delay.test for the node,
 * long press = proxy.definition sheet.
 *
 * Latency inputs are plain @Prop values computed by the parent view from
 * ProxiesState (delay ms / hasDelay / testing) so ArkUI re-renders the card
 * when a delay.test result or a delay.run event lands.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { delayKind } from '../../services/models/ProxyModels';

/**
 * Grid width of one card at a given ProxiesLayout, matching the official
 * column count on a phone: tight 3, standard 2, loose 1.
 */
export function proxyCardGridWidth(layout: string): string {
  if (layout === 'loose') {
    return '100%';
  }
  if (layout === 'tight') {
    return '32%';
  }
  return '49%';
}

@Component
export struct ProxyNodeCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop name: string = '';
  @Prop nodeType: string = '';
  @Prop groupName: string = '';
  @Prop pinned: boolean = false;
  @Prop selected: boolean = false;
  @Prop cardType: string = 'standard';
  /** Kept for callers; official proxy cards draw no per-node icon tile. */
  @Prop iconStyle: string = 'filled';
  @Prop layout: string = 'standard';
  /** Latency in ms: >0 ms, -1 timeout, -2 failure; valid only when hasDelay. */
  @Prop delay: number = 0;
  @Prop hasDelay: boolean = false;
  @Prop testing: boolean = false;
  onSelect: (name: string) => void = () => {
  };
  onTest: (name: string) => void = () => {
  };
  onDefinition: (name: string) => void = () => {
  };

  private isCompact(): boolean {
    return this.cardType === 'compact';
  }

  private isLoose(): boolean {
    return this.cardType === 'loose';
  }

  private delayText(): string {
    if (!this.hasDelay) {
      return '';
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

  private cardBg(): string {
    if (this.selected) {
      return this.theme.colors.primaryContainer;
    }
    // ThemeManager's raised card level (light and dark), same as Card.ets.
    return this.theme.colors.surface;
  }

  private cardBorder(): string {
    return this.selected ? this.theme.colors.primaryContainer : this.theme.colors.outlineVariant;
  }

  @Builder
  selectionBadge(pin: boolean) {
    Stack() {
      if (pin) {
        Image($r('app.media.ic_pin'))
          .width(12)
          .height(12)
          .fillColor(this.selected ? this.theme.colors.onPrimary : this.theme.colors.onPrimaryContainer)
          .objectFit(ImageFit.Contain)
      } else {
        Image($r('app.media.ic_check'))
          .width(13)
          .height(13)
          .fillColor(this.theme.colors.onPrimary)
          .objectFit(ImageFit.Contain)
      }
    }
    .width(20)
    .height(20)
    .borderRadius(10)
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
    .backgroundColor(pin
      ? (this.selected ? this.theme.colors.primary : this.theme.colors.primaryContainer)
      : this.theme.colors.primary)
    .margin({ top: 1 })
  }

  @Builder
  delaySlot() {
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
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      } else {
        Image($r('app.media.ic_bolt'))
          .width(15)
          .height(15)
          .fillColor(this.theme.colors.onSurfaceVariant)
          .opacity(0.6)
          .objectFit(ImageFit.Contain)
      }
    }
    .height(18)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.onTest(this.name);
    })
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 4 }) {
        Text(this.name)
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Normal)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(this.isCompact() ? 1 : 2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.pinned) {
          this.selectionBadge(true)
        } else if (this.selected) {
          this.selectionBadge(false)
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      if (this.isLoose()) {
        Column({ space: 6 }) {
          Text(this.nodeType)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          this.delaySlot()
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      } else {
        Row({ space: 8 }) {
          Text(this.nodeType)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          this.delaySlot()
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
    }
    .width(proxyCardGridWidth(this.layout))
    .padding({
      left: 12,
      right: 12,
      top: this.isCompact() ? 9 : 11,
      bottom: this.isCompact() ? 9 : 11
    })
    .margin({ bottom: 8 })
    .borderRadius(16)
    .backgroundColor(this.cardBg())
    .border({ width: 1, color: this.cardBorder() })
    .onClick(() => {
      this.onSelect(this.name);
    })
    .gesture(
      LongPressGesture({ repeat: false })
        .onAction((_event: GestureEvent) => {
          this.onDefinition(this.name);
        })
    )
  }
}
