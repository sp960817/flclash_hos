/**
 * Proxy node card (FlClash v0.9.7 `views/proxies/card.dart`).
 *
 * Shows the node icon tile (iconStyle filled/plain/hidden), its name, the
 * outbound type badge, the selected marker (group.now) and the latency badge
 * (colour thresholds from FlClash lib/ui/delay_color.dart: <0 error, <600
 * success, else warning; a spinner while that node is being tested).
 *
 * Gestures: tap = proxy.select, tap on the latency badge = delay.test for the
 * node, long press = proxy.definition sheet.
 *
 * Latency inputs are plain @Prop values computed by the parent view from
 * ProxiesState (delay ms / hasDelay / testing) so ArkUI re-renders the card
 * when a delay.test result or a delay.run event lands.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { delayKind, nodeTypeInitials } from '../../services/models/ProxyModels';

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

  private cardWidth(): string {
    if (this.cardType === 'loose') {
      return '100%';
    }
    if (this.cardType === 'compact') {
      return '32%';
    }
    return '48.5%';
  }

  private cardPadding(): number {
    const base: number = this.cardType === 'compact' ? 8 : 12;
    if (this.layout === 'tight') {
      return base - 2;
    }
    if (this.layout === 'loose') {
      return base + 2;
    }
    return base;
  }

  /** Vertical rhythm between cards: ProxiesLayout tight/standard/loose. */
  private cardGap(): number {
    if (this.layout === 'tight') {
      return 4;
    }
    if (this.layout === 'loose') {
      return 12;
    }
    return 8;
  }

  private nameSize(): number {
    return this.theme.scaled(this.cardType === 'compact' ? 13 : 15);
  }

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
    if (this.testing) {
      return this.theme.colors.onSurfaceVariant;
    }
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
    return this.selected ? this.theme.colors.primaryContainer : this.theme.colors.surface;
  }

  private cardFg(): string {
    return this.selected ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurface;
  }

  private tileSize(): number {
    return this.cardType === 'compact' ? 26 : 32;
  }

  @Builder
  iconTile() {
    Stack() {
      Text(nodeTypeInitials(this.nodeType))
        .fontSize(this.theme.scaled(this.cardType === 'compact' ? 10 : 11))
        .fontWeight(FontWeight.Bold)
        .fontColor(this.iconStyle === 'filled' ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
    }
    .width(this.tileSize())
    .height(this.tileSize())
    .borderRadius(this.cardType === 'compact' ? 8 : 10)
    .backgroundColor(this.iconStyle === 'filled' ? this.theme.colors.primaryContainer : '#00000000')
    .border({ width: this.iconStyle === 'plain' ? 1 : 0, color: this.theme.colors.outlineVariant })
  }

  @Builder
  delayBadge() {
    Row({ space: 4 }) {
      if (this.testing) {
        LoadingProgress()
          .width(14)
          .height(14)
          .color(this.theme.colors.primary)
      } else {
        Text(this.delayText())
          .fontSize(this.theme.scaled(this.cardType === 'compact' ? 10 : 12))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.delayColor())
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
      }
    }
    .padding({ left: 6, right: 6, top: 3, bottom: 3 })
    .borderRadius(8)
    .backgroundColor(this.theme.colors.surfaceContainerHigh)
    .onClick(() => {
      this.onTest(this.name);
    })
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        if (this.iconStyle !== 'hidden') {
          this.iconTile()
        }
        Column({ space: 2 }) {
          Text(this.name)
            .fontSize(this.nameSize())
            .fontWeight(this.selected ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.cardFg())
            .fontFamily(this.theme.fontFamily)
            .maxLines(this.cardType === 'compact' ? 1 : 2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Row({ space: 4 }) {
            Text(this.nodeType)
              .fontSize(this.theme.scaled(10))
              .fontColor(this.selected ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .borderRadius(5)
              .backgroundColor(this.selected ? '#33000000' : this.theme.colors.surfaceContainerHigh)
            if (this.pinned) {
              Text('📌').fontSize(this.theme.scaled(12))
            } else if (this.selected) {
              Image($r('app.media.ic_check'))
                .width(14)
                .height(14)
                .fillColor(this.theme.colors.primary)
                .objectFit(ImageFit.Contain)
            }
          }
          .alignItems(VerticalAlign.Center)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.cardType !== 'loose') {
          this.delayBadge()
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.cardType === 'loose') {
        Row() {
          Blank()
          this.delayBadge()
        }
        .width('100%')
      }
    }
    .width(this.cardWidth())
    .padding(this.cardPadding())
    .margin({ bottom: this.cardGap() })
    .borderRadius(this.cardType === 'compact' ? 12 : 14)
    .backgroundColor(this.cardBg())
    .border({ width: this.selected ? 1.5 : 1, color: this.selected ? this.theme.colors.primary : this.theme.colors.outlineVariant })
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
