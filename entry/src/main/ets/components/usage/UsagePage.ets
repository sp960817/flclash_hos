/**
 * Usage page (WS6, C12) — FlClash v0.9.7 views/usage/*: day / week / month bar
 * chart, up/down totals, dimension chips (app / domain / host / node) with
 * search, and the ranked detail list. Data comes from the local UsageState
 * store (usage.take → persist → usage.ack).
 *
 * Registered on the built-in route id 'usage' by registerWs6Pages().
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import {
  UsageDimension,
  UsageRange,
  UsageRank,
  UsageState,
  UsageSum,
  usageDayOf
} from '../../services/state/UsageState';
import { trafficText } from '../../services/models/DashboardModels';
import { SegmentedControl } from '../common/SegmentedControl';
import { SubPageArg } from '../../services/SubPageRegistry';

/**
 * Short weekday names, Monday first (FlClash: DateFormat.E(locale) in the week
 * bars). ArkTS has no Intl, so the CLDR abbreviated names for the 7 locales
 * are kept here; an unknown locale falls back to English.
 */
function shortWeekdays(locale: string): string[] {
  if (locale === 'zh') {
    return ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  }
  if (locale === 'ja') {
    return ['月', '火', '水', '木', '金', '土', '日'];
  }
  if (locale === 'ko') {
    return ['월', '화', '수', '목', '금', '토', '일'];
  }
  if (locale === 'ru') {
    return ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'];
  }
  if (locale === 'es') {
    return ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
  }
  if (locale === 'fr') {
    return ['lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'];
  }
  return ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
}

@Component
export struct UsagePage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State period: string = 'day';
  @State pageOffset: number = 0;
  @State dimension: string = 'app';
  @State query: string = '';
  @State revision: number = 0;
  private store: AppStore = AppStore.get();
  private usage: UsageState = UsageState.ensure();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.usage = UsageState.ensure();
    this.unsub = this.store.subscribe(() => {
      this.revision++;
    });
    this.usage.collectNow();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  // ---- derived data ---------------------------------------------------------

  private range(): UsageRange {
    return UsageRange.of(this.period, this.pageOffset, new Date());
  }

  private bars(): UsageSum[] {
    return this.usage.bars(this.range());
  }

  private totals(): UsageSum {
    const sum = new UsageSum();
    for (const b of this.bars()) {
      sum.add(b);
    }
    return sum;
  }

  private maxBar(): number {
    let max = 1;
    for (const b of this.bars()) {
      if (b.total() > max) {
        max = b.total();
      }
    }
    return max;
  }

  private downHeight(v: UsageSum): number {
    const h: number = v.down / this.maxBar() * 108;
    return h < 0.5 ? 0 : h;
  }

  private upHeight(v: UsageSum): number {
    const h: number = v.up / this.maxBar() * 108;
    return h < 0.5 ? 0 : h;
  }

  private terms(): string[] {
    const out: string[] = [];
    const parts: string[] = this.query.trim().split(' ');
    for (const p of parts) {
      if (p !== '') {
        out.push(p);
      }
    }
    return out;
  }

  private topRows(): UsageRank[] {
    const r: UsageRange = this.range();
    const dim: UsageDimension = this.dimension as UsageDimension;
    return this.usage.ranking(dim, r.from(), r.to(), this.terms(), 12);
  }

  private nameCount(): number {
    const r: UsageRange = this.range();
    return this.usage.nameCount(this.dimension as UsageDimension, r.from(), r.to());
  }

  private periodOptions(): string[] {
    return [Strings.t(K.usageDay), Strings.t(K.usageThisWeek), Strings.t(K.usageThisMonth)];
  }

  private periodValues(): string[] {
    return ['day', 'week', 'month'];
  }

  private totalLabel(): string {
    const r: UsageRange = this.range();
    const now: UsageRange = UsageRange.of(this.period, 0, new Date());
    if (this.period === 'day') {
      if (this.pageOffset === 0) {
        return Strings.t(K.usageToday);
      }
      if (this.pageOffset === 1) {
        return Strings.t(K.usageYesterday);
      }
      return r.label();
    }
    if (this.period === 'week') {
      if (this.pageOffset === 0) {
        return Strings.t(K.usageThisWeek);
      }
      if (this.pageOffset === 1) {
        return Strings.t(K.usageLastWeek);
      }
      return r.label();
    }
    if (this.pageOffset === 0) {
      return Strings.t(K.usageThisMonth);
    }
    if (this.pageOffset === 1) {
      return Strings.t(K.usageLastMonth);
    }
    return r.label();
  }

  private canGoNext(): boolean {
    return this.pageOffset > 0;
  }

  private canGoPrev(): boolean {
    return this.pageOffset < 12;
  }

  private dimLabel(dim: string): string {
    if (dim === 'domain') {
      return Strings.t(K.usageDomains);
    }
    if (dim === 'host') {
      return Strings.t(K.usageHosts);
    }
    if (dim === 'node') {
      return Strings.t(K.usageNodes);
    }
    return Strings.t(K.usageApps);
  }

  private shownName(name: string): string {
    if (name === '') {
      return this.dimension === 'app' ? Strings.t(K.unknown) : Strings.t(K.other);
    }
    if (this.dimension === 'node' && name === 'DIRECT') {
      return Strings.t(K.direct);
    }
    return name;
  }

  private barLabel(index: number, count: number): string {
    if (this.period === 'day') {
      if (index === 0 || index === 6 || index === 12 || index === 18 || index === 23) {
        return index.toString();
      }
      return '';
    }
    if (this.period === 'week') {
      const names: string[] = shortWeekdays(Strings.current());
      const date: Date = this.range().dateOfBar(index);
      return names[date.getDay() === 0 ? 6 : date.getDay() - 1];
    }
    const date: Date = this.range().dateOfBar(index);
    const day: number = date.getDate();
    if (count <= 10 || day === 1 || day === 10 || day === 20 || day === count) {
      return day.toString();
    }
    return '';
  }

  private toggleRecording(value: boolean): void {
    this.usage.setStatsOn(value);
    this.revision++;
  }

  @Builder
  chip(label: string, selected: boolean, onTap: () => void) {
    Text(label)
      .fontSize(this.theme.scaled(12))
      .fontWeight(selected ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(selected ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .margin({ right: 6, top: 2, bottom: 2 })
      .borderRadius(14)
      .backgroundColor(selected ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
      .onClick(() => {
        onTap();
      })
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        // ---- recording switch + state ----
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(this.usage.statsOn ? Strings.t(K.coreRunning) : Strings.t(K.usageNotRecording))
              .fontSize(this.theme.scaled(13))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.usage.statsOn ? this.theme.colors.onSurface : this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
            if (!this.usage.statsOn) {
              Text(Strings.t(K.usageOffDesc))
                .fontSize(this.theme.scaled(11))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.usage.statsOn })
            .selectedColor(this.theme.colors.primary)
            .switchPointColor(this.theme.colors.onPrimary)
            .onChange((value: boolean) => {
              if (value !== this.usage.statsOn) {
                this.toggleRecording(value);
              }
            })
        }
        .width('100%')
        .padding(14)
        .borderRadius(20)
        .backgroundColor(this.theme.colors.surface)
        .alignItems(VerticalAlign.Center)

        // ---- period + range nav ----
        SegmentedControl({
          options: this.periodOptions(),
          values: this.periodValues(),
          selected: this.period,
          onSelect: (value: string) => {
            this.period = value;
            this.pageOffset = 0;
            this.revision++;
          }
        })

        Row({ space: 8 }) {
          Text('‹')
            .fontSize(22)
            .fontColor(this.canGoNext() ? this.theme.colors.onSurface : this.theme.colors.outlineVariant)
            .width(36)
            .height(36)
            .textAlign(TextAlign.Center)
            .borderRadius(12)
            .backgroundColor(this.theme.colors.surfaceContainer)
            .onClick(() => {
              if (this.canGoNext()) {
                this.pageOffset--;
                this.revision++;
              }
            })
          Text(this.totalLabel())
            .fontSize(this.theme.scaled(14))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
          Text('›')
            .fontSize(22)
            .fontColor(this.canGoPrev() ? this.theme.colors.onSurface : this.theme.colors.outlineVariant)
            .width(36)
            .height(36)
            .textAlign(TextAlign.Center)
            .borderRadius(12)
            .backgroundColor(this.theme.colors.surfaceContainer)
            .onClick(() => {
              if (this.canGoPrev()) {
                this.pageOffset++;
                this.revision++;
              }
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        // ---- summary ----
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(Strings.t(K.total))
              .fontSize(this.theme.scaled(11))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
            Text(trafficText(this.totals().total()))
              .fontSize(this.theme.scaled(18))
              .fontWeight(FontWeight.Bold)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Column({ space: 2 }) {
            Text(Strings.t(K.upload))
              .fontSize(this.theme.scaled(11))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
            Text(trafficText(this.totals().up))
              .fontSize(this.theme.scaled(15))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.primary)
              .fontFamily(this.theme.fontFamily)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Column({ space: 2 }) {
            Text(Strings.t(K.download))
              .fontSize(this.theme.scaled(11))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
            Text(trafficText(this.totals().down))
              .fontSize(this.theme.scaled(15))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.success)
              .fontFamily(this.theme.fontFamily)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .padding(14)
        .borderRadius(20)
        .backgroundColor(this.theme.colors.surface)

        // ---- bars ----
        Column({ space: 4 }) {
          Row() {
            ForEach(this.bars(), (v: UsageSum, i: number) => {
              Column() {
                Blank()
                if (this.upHeight(v) > 0) {
                  Rect()
                    .width('100%')
                    .height(this.upHeight(v))
                    .fill(this.theme.colors.primary)
                    .radius(1)
                }
                if (this.downHeight(v) > 0) {
                  Rect()
                    .width('100%')
                    .height(this.downHeight(v))
                    .fill(this.theme.colors.primaryContainer)
                    .radius(1)
                }
              }
              .height(108)
              .layoutWeight(1)
              .margin({ left: 1, right: 1 })
            }, (v: UsageSum, i: number) => this.period + ':' + i.toString() + ':' + v.up.toString() + ':' + v.down.toString())
          }
          .width('100%')
          .height(108)
          .alignItems(VerticalAlign.Bottom)

          Row() {
            ForEach(this.bars(), (v: UsageSum, i: number) => {
              Text(this.barLabel(i, this.bars().length))
                .fontSize(9)
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .textAlign(TextAlign.Center)
                .maxLines(1)
                .layoutWeight(1)
            }, (v: UsageSum, i: number) => 'lbl' + this.period + ':' + i.toString())
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(20)
        .backgroundColor(this.theme.colors.surface)

        // ---- dimension chips ----
        Flex({ wrap: FlexWrap.Wrap }) {
          this.chip(Strings.t(K.usageApps), this.dimension === 'app', () => {
            this.dimension = 'app';
            this.revision++;
          })
          this.chip(Strings.t(K.usageDomains), this.dimension === 'domain', () => {
            this.dimension = 'domain';
            this.revision++;
          })
          this.chip(Strings.t(K.usageHosts), this.dimension === 'host', () => {
            this.dimension = 'host';
            this.revision++;
          })
          this.chip(Strings.t(K.usageNodes), this.dimension === 'node', () => {
            this.dimension = 'node';
            this.revision++;
          })
        }
        .width('100%')

        TextInput({ placeholder: Strings.t(K.search), text: this.query })
          .height(40)
          .fontSize(this.theme.scaled(13))
          .backgroundColor(this.theme.colors.surface)
          .borderRadius(14)
          .onChange((value: string) => {
            this.query = value;
            this.revision++;
          })

        // ---- ranked list ----
        Column({ space: 2 }) {
          if (this.topRows().length === 0) {
            Text(this.usage.recorded() ? Strings.t(K.usageNoTraffic) : Strings.t(K.usageNotRecording))
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ top: 14, bottom: 14 })
              .textAlign(TextAlign.Center)
          } else {
            ForEach(this.topRows(), (row: UsageRank, index: number) => {
              Row({ space: 10 }) {
                Text((index + 1).toString())
                  .fontSize(this.theme.scaled(12))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .width(22)
                Column({ space: 2 }) {
                  Text(this.shownName(row.name))
                    .fontSize(this.theme.scaled(14))
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.theme.colors.onSurface)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                  Text(Strings.t(K.upload) + ' ' + trafficText(row.up) + ' · ' + Strings.t(K.download) + ' ' + trafficText(row.down))
                    .fontSize(this.theme.scaled(11))
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .fontFamily(this.theme.fontFamily)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(trafficText(row.total()))
                  .fontSize(this.theme.scaled(13))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .alignItems(VerticalAlign.Center)
            }, (row: UsageRank, index: number) => this.dimension + ':' + this.period + ':' + this.pageOffset.toString() + ':'
              + row.name + ':' + row.up.toString() + ':' + row.down.toString())
          }
          if (this.nameCount() > this.topRows().length && this.terms().length === 0) {
            Text(Strings.t(K.usageLargestShown, [this.topRows().length]))
              .fontSize(this.theme.scaled(11))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 6, bottom: 4 })
          }
        }
        .width('100%')
        .padding({ top: 4, bottom: 4 })
        .borderRadius(20)
        .backgroundColor(this.theme.colors.surface)

        // ---- recent days (today card detail) ----
        Column({ space: 6 }) {
          Text(Strings.t(K.usageWeek))
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
          ForEach(this.usage.recent(7), (v: UsageSum, i: number) => {
            Row() {
              Text(usageDayOf(new Date(Date.now() - (6 - i) * 24 * 3600 * 1000)).toString())
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .layoutWeight(1)
              Text(trafficText(v.up) + ' ↑ / ' + trafficText(v.down) + ' ↓')
                .fontSize(this.theme.scaled(12))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 4, bottom: 4 })
          }, (v: UsageSum, i: number) => 'recent' + i.toString() + ':' + v.up.toString() + ':' + v.down.toString())
        }
        .width('100%')
        .padding({ top: 12, bottom: 10 })
        .borderRadius(20)
        .backgroundColor(this.theme.colors.surface)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 28 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }
}

/** Route builder for SubPageRegistry id 'usage' (overrides the built-in placeholder). */
@Builder
export function usagePageBuilder(_arg: SubPageArg) {
  UsagePage()
}
