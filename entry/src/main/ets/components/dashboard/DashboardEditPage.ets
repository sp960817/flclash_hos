/**
 * Dashboard editor + card sheets (WS6) — FlClash v0.9.7 views/dashboard/edit.dart,
 * slot_sheet.dart, status_settings.dart:
 *
 *   DashboardEditPage      reorder / remove the cards on the dashboard, add the
 *                          ones that are off it, reset to the phone defaults
 *   SlotSheet              pick a card to take the place of the card in `slotIndex`
 *   StatusSettingsSheet    status card: exit address on/off + classic / bloom style
 *   MemorySettingsSheet    memory card: distribution / trend
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { DashboardState } from '../../services/state/DashboardState';
import { DASHBOARD_WIDGETS, DashboardWidgetDef, WIDGET_CURRENT_OUTBOUND, widgetDefOf } from '../../services/models/DashboardModels';
import { BottomSheet } from '../common/Sheet';
import { SwitchRow } from '../common/SwitchRow';
import { StatusCard } from './WidgetCards';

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
  controlButton(label: string, color: string, bg: string, enabled: boolean, onTap: () => void) {
    Text(label)
      .fontSize(this.theme.scaled(15))
      .fontWeight(FontWeight.Medium)
      .fontColor(enabled ? color : this.theme.colors.outlineVariant)
      .fontFamily(this.theme.fontFamily)
      .textAlign(TextAlign.Center)
      .width(36)
      .height(36)
      .borderRadius(12)
      .backgroundColor(enabled ? bg : this.theme.colors.surfaceContainer)
      .opacity(enabled ? 1 : 0.5)
      .onClick(() => {
        if (enabled) {
          onTap();
        }
      })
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

  @Builder
  editor() {
    Column() {
      Row({ space: 8 }) {
        Text(Strings.t(K.edit))
          .fontSize(this.theme.scaled(20))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        Text(Strings.t(K.done))
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(14)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')
      .padding({ left: 20, right: 16, top: 14, bottom: 10 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 8 }) {
          Text(Strings.t(K.dashboard))
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 4, top: 4 })

          ForEach(this.slots, (id: string, index: number) => {
            Row({ space: 8 }) {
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
                this.controlButton('⇄', this.theme.colors.primary, this.theme.colors.surfaceContainerHigh, true,
                  () => {
                    this.slotIndex = index;
                    this.slotSheet = true;
                  })
              }
              this.controlButton('↑', this.theme.colors.onSurface, this.theme.colors.surfaceContainerHigh, index > 0,
                () => {
                  this.move(index, -1);
                })
              this.controlButton('↓', this.theme.colors.onSurface, this.theme.colors.surfaceContainerHigh,
                index < this.slots.length - 1, () => {
                  this.move(index, 1);
                })
              if (this.removable(id)) {
                this.controlButton('✕', this.theme.colors.error, this.theme.colors.surfaceContainerHigh, true,
                  () => {
                    this.remove(id);
                  })
              }
            }
            .width('100%')
            .padding({ left: 14, right: 10, top: 10, bottom: 10 })
            .borderRadius(18)
            .backgroundColor(this.theme.colors.surface)
            .alignItems(VerticalAlign.Center)
          }, (id: string, index: number) => id + ':' + index.toString() + ':' + this.rev.toString())

          Text(Strings.t(K.dashboardAddableSection))
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 4, top: 14 })

          if (this.addable.length === 0) {
            Text('—')
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ left: 4, top: 4 })
          } else {
            ForEach(this.addable, (id: string) => {
              Row({ space: 8 }) {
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
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(Strings.t(K.add))
                  .fontSize(this.theme.scaled(13))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.onPrimary)
                  .fontFamily(this.theme.fontFamily)
                  .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                  .borderRadius(14)
                  .backgroundColor(this.theme.colors.primary)
                  .onClick(() => {
                    this.add(id);
                  })
              }
              .width('100%')
              .padding({ left: 14, right: 10, top: 10, bottom: 10 })
              .borderRadius(18)
              .backgroundColor(this.theme.colors.surface)
              .alignItems(VerticalAlign.Center)
            }, (id: string) => 'add-' + id)
          }

          Text(Strings.t(K.reset))
            .fontSize(this.theme.scaled(13))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 16, right: 16, top: 10, bottom: 10 })
            .borderRadius(14)
            .backgroundColor(this.theme.colors.surfaceContainer)
            .margin({ top: 14 })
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
    .backgroundColor(this.theme.colors.background)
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

      if (this.candidates.length === 0) {
        Text('—')
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
      } else {
        ForEach(this.candidates, (id: string) => {
          Row({ space: 8 }) {
            Text(this.titleOf(id))
              .fontSize(this.theme.scaled(15))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .layoutWeight(1)
            Text(Strings.t(K.add))
              .fontSize(this.theme.scaled(12))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.primary)
              .fontFamily(this.theme.fontFamily)
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .borderRadius(16)
          .backgroundColor(this.theme.colors.surfaceContainer)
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

  build() {
    Column({ space: 10 }) {
      SwitchRow({
        title: Strings.t(K.statusExitAddress),
        subtitle: Strings.t(K.statusExitAddressDesc),
        isOn: this.st(this.rev).statusCardExitAddress,
        onToggle: (value: boolean) => {
          this.st(this.rev).setStatusCardExitAddress(value);
        }
      })

      Text(Strings.t(K.style))
        .fontSize(this.theme.scaled(12))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ top: 6 })

      Column({ space: 4 }) {
        StatusCard({
          preview: true,
          cardStyle: 'classic',
          rev: this.rev
        })
        .onClick(() => {
          this.st(this.rev).setStatusCardStyle('classic');
        })
        Row() {
          Text(Strings.t(K.statusStyleClassic))
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .layoutWeight(1)
          if (this.st(this.rev).statusCardStyle === 'classic') {
            Text('✓').fontSize(16).fontColor(this.theme.colors.primary)
          }
        }
        .width('100%')
        .padding({ left: 6, right: 6, top: 6, bottom: 6 })
        .onClick(() => {
          this.st(this.rev).setStatusCardStyle('classic');
        })
      }
      .width('100%')

      Column({ space: 4 }) {
        StatusCard({
          preview: true,
          cardStyle: 'bloom',
          rev: this.rev
        })
        .onClick(() => {
          this.st(this.rev).setStatusCardStyle('bloom');
        })
        Row() {
          Text(Strings.t(K.statusStyleBloom))
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .layoutWeight(1)
          if (this.st(this.rev).statusCardStyle === 'bloom') {
            Text('✓').fontSize(16).fontColor(this.theme.colors.primary)
          }
        }
        .width('100%')
        .padding({ left: 6, right: 6, top: 6, bottom: 6 })
        .onClick(() => {
          this.st(this.rev).setStatusCardStyle('bloom');
        })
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

  @Builder
  option(title: string, selected: boolean, onTap: () => void) {
    Row() {
      Text(title)
        .fontSize(this.theme.scaled(15))
        .fontWeight(selected ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
      if (selected) {
        Text('✓').fontSize(16).fontColor(this.theme.colors.primary)
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 14, bottom: 14 })
    .borderRadius(16)
    .backgroundColor(selected ? this.theme.colors.primaryContainer : this.theme.colors.surfaceContainer)
    .onClick(() => {
      onTap();
    })
  }

  build() {
    Column({ space: 8 }) {
      Text(Strings.t(K.memoryCardSettings))
        .fontSize(this.theme.scaled(13))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
      this.option(Strings.t(K.memoryDistribution), !this.st(this.rev).memoryTrend, () => {
        this.st(this.rev).setMemoryTrend(false);
      })
      this.option(Strings.t(K.memoryTrend), this.st(this.rev).memoryTrend, () => {
        this.st(this.rev).setMemoryTrend(true);
      })
    }
    .width('100%')
  }
}
