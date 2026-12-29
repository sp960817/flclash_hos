/**
 * Dashboard editor + card sheets (WS6) — FlClash v0.9.7 views/dashboard/edit.dart,
 * slot_sheet.dart, status_settings.dart:
 *
 *   DashboardEditPage      reorder / remove the cards on the dashboard, add the
 *                          ones that are off it, reset to the phone defaults
 *   SlotSheet              pick a card to take the place of the card in `slotIndex`
 *   StatusSettingsSheet    status card: exit address on/off + classic / bloom style
 *   MemorySettingsSheet    memory card: distribution / trend
 *
 * Layout follows the dashboard's visual language: page surface, 22-radius rows
 * with a 40 tone icon tile, footnote section labels, selection check badges on
 * the style previews.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { DashboardState } from '../../services/state/DashboardState';
import { DASHBOARD_WIDGETS, DashboardWidgetDef, WIDGET_CURRENT_OUTBOUND, widgetDefOf } from '../../services/models/DashboardModels';
import { BottomSheet } from '../common/Sheet';
import { StatusCard } from './WidgetCards';
import {
  DASH_BLOCK_RADIUS,
  dashCard,
  dashPage,
  dashSeries2,
  dashTone,
  dashWidgetGlyph
} from './DashboardStyle';

@Component
export struct DashboardEditPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State rev: number = 0;
  @State slots: string[] = [];
  @State addable: string[] = [];
  onClose: () => void = () => {
  };
  @State slotSheet: boolean = false;
  @State slotIndex: number = 0;
  private layoutKey: string = '';
  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    DashboardState.ensure();
    this.unsub = this.store.subscribe(() => {
      this.sync();
    }, ['dashboard', 'core']);
    this.sync();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private sync(): void {
    const st: DashboardState | null = DashboardState.peek();
    if (st === null) {
      return;
    }
    const key: string = st.slots.join('|');
    if (this.layoutKey === key) {
      return;
    }
    this.layoutKey = key;
    this.slots = st.slots.slice();
    this.addable = st.addableWidgets();
    this.rev++;
  }

  private titleOf(id: string): string {
    const def: DashboardWidgetDef | null = widgetDefOf(id);
    return def !== null ? Strings.t(def.titleKey) : id;
  }

  private descOf(id: string): string {
    const def: DashboardWidgetDef | null = widgetDefOf(id);
    if (def === null || def.descKey === '') {
      return '';
    }
    return Strings.t(def.descKey);
  }

  private removable(id: string): boolean {
    return id !== WIDGET_CURRENT_OUTBOUND;
  }

  private move(index: number, delta: number): void {
    const st: DashboardState | null = DashboardState.peek();
    if (st !== null) {
      st.moveWidget(index, delta);
      this.sync();
    }
  }

  private remove(id: string): void {
    const st: DashboardState | null = DashboardState.peek();
    if (st !== null) {
      st.removeWidget(id);
      this.sync();
    }
  }

  private add(id: string): void {
    const st: DashboardState | null = DashboardState.peek();
    if (st !== null) {
      st.addWidget(id);
      this.sync();
    }
  }

  private reset(): void {
    const st: DashboardState | null = DashboardState.peek();
    if (st !== null) {
      st.resetLayout();
      this.sync();
    }
  }

  @Builder
  control(icon: Resource, angle: number, color: string, enabled: boolean, onTap: () => void) {
    Row() {
      Image(icon)
        .width(16)
        .height(16)
        .fillColor(color)
        .objectFit(ImageFit.Contain)
        .rotate({ angle: angle })
    }
    .width(30)
    .height(30)
    .justifyContent(FlexAlign.Center)
    .borderRadius(15)
    .backgroundColor(dashTone(this.theme))
    .opacity(enabled ? 1 : 0.35)
    .onClick(() => {
      if (enabled) {
        onTap();
      }
    })
  }

  @Builder
  sectionLabel(text: string, topPad: number) {
    Text(text)
      .fontSize(this.theme.scaled(12))
      .fontWeight(FontWeight.Medium)
      .fontColor(this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .width('100%')
      .padding({ left: 8, right: 8, top: topPad, bottom: 6 })
  }

  @Builder
  editor() {
    Column() {
      Row({ space: 8 }) {
        Text(Strings.t(K.edit))
          .fontSize(this.theme.scaled(26))
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme.colors.onBackground)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        Row() {
          Image($r('app.media.ic_check'))
            .width(22)
            .height(22)
            .fillColor(this.theme.colors.primary)
            .objectFit(ImageFit.Contain)
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .borderRadius(20)
        .backgroundColor(dashTone(this.theme))
        .accessibilityText(Strings.t(K.done))
        .onClick(() => {
          this.onClose();
        })
      }
      .width('100%')
      .padding({ left: 20, right: 16, top: 10, bottom: 8 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 8 }) {
          this.sectionLabel(Strings.t(K.dashboard), 4)

          ForEach(this.slots, (id: string, index: number) => {
            Row({ space: 10 }) {
              Row() {
                Image(dashWidgetGlyph(id))
                  .width(20)
                  .height(20)
                  .fillColor(this.theme.colors.onSurfaceVariant)
                  .objectFit(ImageFit.Contain)
              }
              .width(40)
              .height(40)
              .justifyContent(FlexAlign.Center)
              .borderRadius(14)
              .backgroundColor(dashTone(this.theme))

              Column({ space: 2 }) {
                Text(this.titleOf(id))
                  .fontSize(this.theme.scaled(15))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (this.descOf(id) !== '') {
                  Text(this.descOf(id))
                    .fontSize(this.theme.scaled(11))
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              if (this.removable(id) && this.addable.length > 0) {
                this.control($r('app.media.ic_tools_update'), 0, this.theme.colors.primary, true,
                  () => {
                    this.slotIndex = index;
                    this.slotSheet = true;
                  })
              }
              this.control($r('app.media.ic_chevron_right'), -90, this.theme.colors.onSurface, index > 0,
                () => {
                  this.move(index, -1);
                })
              this.control($r('app.media.ic_chevron_right'), 90, this.theme.colors.onSurface,
                index < this.slots.length - 1, () => {
                  this.move(index, 1);
                })
              if (this.removable(id)) {
                this.control($r('app.media.ic_close'), 0, this.theme.colors.error, true,
                  () => {
                    this.remove(id);
                  })
              }
            }
            .width('100%')
            .constraintSize({ minHeight: 64 })
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius(DASH_BLOCK_RADIUS)
            .backgroundColor(dashCard(this.theme))
            .alignItems(VerticalAlign.Center)
          }, (id: string, index: number) => id + ':' + index.toString() + ':' + this.rev.toString())

          this.sectionLabel(Strings.t(K.dashboardAddableSection), 10)

          if (this.addable.length === 0) {
            Text('—')
              .fontSize(this.theme.scaled(14))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ left: 8, top: 4 })
          } else {
            ForEach(this.addable, (id: string) => {
              Row({ space: 10 }) {
                Row() {
                  Image(dashWidgetGlyph(id))
                    .width(20)
                    .height(20)
                    .fillColor(this.theme.colors.onSurfaceVariant)
                    .objectFit(ImageFit.Contain)
                }
                .width(40)
                .height(40)
                .justifyContent(FlexAlign.Center)
                .borderRadius(14)
                .backgroundColor(dashTone(this.theme))

                Column({ space: 2 }) {
                  Text(this.titleOf(id))
                    .fontSize(this.theme.scaled(15))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.theme.colors.onSurface)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (this.descOf(id) !== '') {
                    Text(this.descOf(id))
                      .fontSize(this.theme.scaled(11))
                      .fontColor(this.theme.colors.onSurfaceVariant)
                      .fontFamily(this.theme.fontFamily)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Row() {
                  Image($r('app.media.ic_add'))
                    .width(16)
                    .height(16)
                    .fillColor(this.theme.colors.primary)
                    .objectFit(ImageFit.Contain)
                }
                .width(32)
                .height(32)
                .justifyContent(FlexAlign.Center)
                .borderRadius(16)
                .backgroundColor(dashTone(this.theme))
              }
              .width('100%')
              .constraintSize({ minHeight: 64 })
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .borderRadius(DASH_BLOCK_RADIUS)
              .backgroundColor(dashCard(this.theme))
              .alignItems(VerticalAlign.Center)
              .accessibilityText(Strings.t(K.add) + ' ' + this.titleOf(id))
              .onClick(() => {
                this.add(id);
              })
            }, (id: string) => 'add-' + id)
          }

          Row() {
            Text(Strings.t(K.reset))
              .fontSize(this.theme.scaled(14))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 12, bottom: 12 })
          .borderRadius(DASH_BLOCK_RADIUS)
          .backgroundColor(dashTone(this.theme))
          .margin({ top: 12 })
          .onClick(() => {
            this.reset();
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 28 })
      }
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(dashPage(this.theme))
  }

  build() {
    Stack() {
      this.editor()
      BottomSheet({ visible: $slotSheet, title: Strings.t(K.dashboard), maxHeightRatio: 0.6 }) {
        SlotSheet({
          slotIndex: this.slotIndex,
          onPicked: () => {
            this.slotSheet = false;
            this.sync();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}

/** Bottom-sheet body: cards available to take the place of slotIndex. */
@Component
export struct SlotSheet {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop slotIndex: number = 0;
  onPicked: () => void = () => {
  };
  @State candidates: string[] = [];
  @State currentLabel: string = '';

  aboutToAppear(): void {
    this.sync();
  }

  private sync(): void {
    const st: DashboardState | null = DashboardState.peek();
    if (st === null) {
      return;
    }
    const current: string = this.slotIndex < st.slots.length ? st.slots[this.slotIndex] : '';
    const def: DashboardWidgetDef | null = widgetDefOf(current);
    this.currentLabel = def !== null ? Strings.t(def.titleKey) : current;
    const out: string[] = [];
    for (const def2 of DASHBOARD_WIDGETS) {
      if (def2.id !== current && st.slots.indexOf(def2.id) < 0) {
        out.push(def2.id);
      }
    }
    this.candidates = out;
  }

  private titleOf(id: string): string {
    const def: DashboardWidgetDef | null = widgetDefOf(id);
    return def !== null ? Strings.t(def.titleKey) : id;
  }

  private descOf(id: string): string {
    const def: DashboardWidgetDef | null = widgetDefOf(id);
    if (def === null || def.descKey === '') {
      return '';
    }
    return Strings.t(def.descKey);
  }

  private pick(id: string): void {
    const st: DashboardState | null = DashboardState.peek();
    if (st !== null) {
      st.replaceWidget(this.slotIndex, id);
    }
    this.onPicked();
  }

  build() {
    Column({ space: 8 }) {
      Text(Strings.t(K.dashboardReplaceCard, [this.currentLabel]))
        .fontSize(this.theme.scaled(13))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 4, right: 4, bottom: 4 })

      if (this.candidates.length === 0) {
        Text('—')
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ left: 4 })
      } else {
        ForEach(this.candidates, (id: string) => {
          Row({ space: 10 }) {
            Row() {
              Image(dashWidgetGlyph(id))
                .width(18)
                .height(18)
                .fillColor(this.theme.colors.onSurfaceVariant)
                .objectFit(ImageFit.Contain)
            }
            .width(34)
            .height(34)
            .justifyContent(FlexAlign.Center)
            .borderRadius(12)
            .backgroundColor(dashCard(this.theme))

            Column({ space: 2 }) {
              Text(this.titleOf(id))
                .fontSize(this.theme.scaled(15))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.descOf(id) !== '') {
                Text(this.descOf(id))
                  .fontSize(this.theme.scaled(11))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Row() {
              Image($r('app.media.ic_add'))
                .width(15)
                .height(15)
                .fillColor(this.theme.colors.primary)
                .objectFit(ImageFit.Contain)
            }
            .width(28)
            .height(28)
            .justifyContent(FlexAlign.Center)
            .borderRadius(14)
            .backgroundColor(dashCard(this.theme))
          }
          .width('100%')
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .borderRadius(18)
          .backgroundColor(dashTone(this.theme))
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.pick(id);
          })
        }, (id: string) => 'cand-' + id)
      }
    }
    .width('100%')
    .padding({ top: 6 })
  }
}

/** Bottom-sheet body: status card settings (exit address + style). */
@Component
export struct StatusSettingsSheet {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;

  private st(_revision: number): DashboardState {
    return DashboardState.ensure();
  }

  private styles(): string[] {
    return ['classic', 'bloom'];
  }

  private styleLabel(style: string): string {
    return style === 'classic' ? Strings.t(K.statusStyleClassic) : Strings.t(K.statusStyleBloom);
  }

  @Builder
  selectionBadge() {
    Row() {
      Image($r('app.media.ic_check'))
        .width(14)
        .height(14)
        .fillColor(this.theme.colors.onPrimary)
        .objectFit(ImageFit.Contain)
    }
    .width(26)
    .height(26)
    .justifyContent(FlexAlign.Center)
    .borderRadius(13)
    .backgroundColor(this.theme.colors.primary)
    .margin({ top: 18, right: 18 })
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        Column({ space: 2 }) {
          Text(Strings.t(K.statusExitAddress))
            .fontSize(this.theme.scaled(15))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.st(this.rev).statusCardExitAddress })
          .selectedColor(this.theme.colors.primary)
          .switchPointColor(this.theme.colors.onPrimary)
          .onChange((value: boolean) => {
            if (value !== this.st(this.rev).statusCardExitAddress) {
              this.st(this.rev).setStatusCardExitAddress(value);
            }
          })
      }
      .width('100%')
      .padding({ left: 14, right: 10, top: 10, bottom: 10 })
      .borderRadius(20)
      .backgroundColor(dashTone(this.theme))
      .alignItems(VerticalAlign.Center)

      Text(Strings.t(K.statusExitAddressDesc))
        .fontSize(this.theme.scaled(12))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 4, right: 4 })

      Text(Strings.t(K.style))
        .fontSize(this.theme.scaled(12))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 4, top: 6 })

      Column({ space: 14 }) {
        ForEach(this.styles(), (style: string) => {
          Stack({ alignContent: Alignment.TopEnd }) {
            Column() {
              StatusCard({
                preview: true,
                cardStyle: style,
                rev: this.rev
              })
            }
            .width('100%')
            .padding(8)
            .borderRadius(DASH_BLOCK_RADIUS + 20)
            .backgroundColor(dashPage(this.theme))

            if (this.st(this.rev).statusCardStyle === style) {
              this.selectionBadge()
            }
          }
          .width('100%')
          .accessibilityText(this.styleLabel(style))
          .onClick(() => {
            this.st(this.rev).setStatusCardStyle(style);
          })
        }, (style: string) => style)
      }
      .width('100%')
    }
    .width('100%')
  }
}

/** Bottom-sheet body: memory card mode (distribution / trend). */
@Component
export struct MemorySettingsSheet {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop rev: number = 0;

  private st(_revision: number): DashboardState {
    return DashboardState.ensure();
  }

  private trendBars(): number[] {
    return [10, 16, 12, 20, 14, 22, 18, 24];
  }

  @Builder
  option(title: string, trend: boolean, selected: boolean, onTap: () => void) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column({ space: 10 }) {
        Text(title)
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (trend) {
          Row({ space: 5 }) {
            ForEach(this.trendBars(), (h: number, i: number) => {
              Column() {
                Row()
                  .width(10)
                  .height(h)
                  .borderRadius(3)
                  .backgroundColor(this.theme.colors.primary)
                  .opacity(0.85)
              }
              .height(26)
              .justifyContent(FlexAlign.End)
            }, (h: number, i: number) => 'tb' + i.toString() + ':' + h.toString())
          }
          .width('100%')
          .height(26)
          .alignItems(VerticalAlign.Bottom)
        } else {
          Row() {
            Row()
              .layoutWeight(42)
              .height(10)
              .backgroundColor(this.theme.colors.primary)
            Row()
              .layoutWeight(58)
              .height(10)
              .backgroundColor(dashSeries2(this.theme))
          }
          .width('100%')
          .height(10)
          .borderRadius(5)
          .clip(true)
        }
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 12 })
      .borderRadius(DASH_BLOCK_RADIUS)
      .backgroundColor(dashTone(this.theme))

      if (selected) {
        Row() {
          Image($r('app.media.ic_check'))
            .width(14)
            .height(14)
            .fillColor(this.theme.colors.onPrimary)
            .objectFit(ImageFit.Contain)
        }
        .width(26)
        .height(26)
        .justifyContent(FlexAlign.Center)
        .borderRadius(13)
        .backgroundColor(this.theme.colors.primary)
        .margin({ top: 10, right: 10 })
      }
    }
    .width('100%')
    .accessibilityText(title)
    .onClick(() => {
      onTap();
    })
  }

  build() {
    Column({ space: 10 }) {
      Text(Strings.t(K.memoryCardSettings))
        .fontSize(this.theme.scaled(12))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 4 })
      this.option(Strings.t(K.memoryDistribution), false, !this.st(this.rev).memoryTrend, () => {
        this.st(this.rev).setMemoryTrend(false);
      })
      this.option(Strings.t(K.memoryTrend), true, this.st(this.rev).memoryTrend, () => {
        this.st(this.rev).setMemoryTrend(true);
      })
    }
    .width('100%')
  }
}
