/**
 * Usage page (WS6, C12) — FlClash v0.9.7 views/usage/*: day / week / month bar
 * chart, up/down totals, dimension chips (app / domain / host / node) with
 * search, and the ranked detail list. Data comes from the local UsageState
 * store (usage.take → persist → usage.ack).
 *
 * Registered on the built-in route id 'usage' by registerWs6Pages().
 *
 * Visual layout follows FlClash v0.9.7 views/usage: the day/week/month
 * segmented control, a UsageCard summary (range header with prev/next,
 * large traffic figure + 60-tick PercentRing proxy share, stacked
 * proxy/direct bars with peak line and selectable bars, UsageSplit figure
 * cards), and ranking cards with inline progress bars.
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
  usageDayOf,
  usageSumOf
} from '../../services/state/UsageState';
import { trafficText } from '../../services/models/DashboardModels';
import { SegmentedControl } from '../common/SegmentedControl';
import { SearchField } from '../common/SearchField';
import { SubPageArg } from '../../services/SubPageRegistry';
import {
  EmptyHint,
  FigureCardView,
  RecordWell,
  series2Color
} from '../requests/RecordsUi';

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

function two(n: number): string {
  return n < 10 ? '0' + n.toString() : n.toString();
}

function monthDay(date: Date): string {
  return two(date.getMonth() + 1) + '-' + two(date.getDate());
}

function firstChar(text: string): string {
  const s: string = text.trim();
  if (s === '') {
    return '?';
  }
  return s.charAt(0).toUpperCase();
}

/** 60-tick clock-like ring: lit ticks show the proxy share (ui/percent_ring.dart). */
@Component
struct PercentRing {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop pct: number = 0;
  @Prop hasTraffic: boolean = false;
  @Prop ringSize: number = 76;

  private ticks(): number[] {
    const out: number[] = [];
    for (let i = 0; i < 60; i++) {
      out.push(i);
    }
    return out;
  }

  private lit(): number {
    if (!this.hasTraffic) {
      return 0;
    }
    const v = Math.max(0, Math.min(100, this.pct));
    return Math.round(v / 100 * 60);
  }

  private ringScale(): number {
    return this.ringSize / 132;
  }

  private stroke(): number {
    return 2.4 * this.ringScale() * 1.12;
  }

  private tickLen(i: number): number {
    return (i % 5 === 0 ? 13 : 8) * this.ringScale();
  }

  private inset(): number {
    return 4 * this.ringScale();
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      ForEach(this.ticks(), (i: number) => {
        Column() {
          Rect()
            .width(this.stroke())
            .height(this.tickLen(i))
            .radius(this.stroke() / 2)
            .fill(i < this.lit() ? this.theme.colors.primary :
              (this.hasTraffic ? series2Color(this.theme) : this.theme.colors.surfaceContainerHigh))
        }
        .width(this.ringSize)
        .height(this.ringSize)
        .alignItems(HorizontalAlign.Center)
        .padding({ top: this.inset() })
        .rotate({ angle: i * 6 })
      }, (i: number) => i.toString() + ':' + (i < this.lit() ? '1' : '0') + ':' +
        this.hasTraffic.toString() + ':' + this.theme.revision.toString())
      Column({ space: 1 }) {
        Text(this.hasTraffic ? this.pct.toString() + '%' : '—')
          .fontSize(this.theme.scaled(15))
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
        if (this.hasTraffic) {
          Text(Strings.t(K.usageProxy))
            .fontSize(this.theme.scaled(9))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
      }
      .alignItems(HorizontalAlign.Center)
    }
    .width(this.ringSize)
    .height(this.ringSize)
  }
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
  @State recording: boolean = true;
  private barsKey: string = '';
  private cachedBars: UsageSum[] = [];
  private peak: number = 0;
  private rankKey: string = '';
  private cachedRanks: UsageRank[] = [];
  private rankPeak: number = 1;
  @State selectedBar: number = -1;
  @State wide: boolean = false;
  @State sortColumn: number = 3;
  @State ascending: boolean = false;
  @State showAll: boolean = false;
  private store: AppStore = AppStore.get();
  private usage: UsageState = UsageState.ensure();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.usage = UsageState.ensure();
    this.revision = this.usage.revision;
    this.recording = this.usage.statsOn;
    this.unsub = this.store.subscribe(() => {
      if (this.revision !== this.usage.revision) {
        this.revision = this.usage.revision;
        this.recording = this.usage.statsOn;
      }
    }, ['usage', 'core']);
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
    const range = this.range();
    const key = this.revision.toString() + ':' + this.period + ':' + range.from().toString();
    if (this.barsKey !== key) {
      this.cachedBars = this.usage.bars(range);
      this.peak = 0;
      for (const bar of this.cachedBars) {
        this.peak = Math.max(this.peak, bar.total());
      }
      this.barsKey = key;
    }
    return this.cachedBars;
  }

  private recentDays(): UsageSum[] {
    return this.revision >= 0 ? this.usage.recent(7) : [];
  }

  private totals(): UsageSum {
    return usageSumOf(this.bars());
  }

  private selectedIndex(): number {
    const list = this.bars();
    if (this.selectedBar < 0 || this.selectedBar >= list.length) {
      return -1;
    }
    return list[this.selectedBar].total() > 0 ? this.selectedBar : -1;
  }

  private shownSum(): UsageSum {
    const idx = this.selectedIndex();
    if (idx >= 0) {
      return this.bars()[idx];
    }
    return this.totals();
  }

  private maxBar(): number {
    this.bars();
    return this.peak;
  }

  /** Bar total height in vp inside the 120 vp chart area. */
  private barHeight(v: UsageSum): number {
    const peak = this.maxBar();
    if (v.total() <= 0 || peak <= 0) {
      return 0;
    }
    return Math.max(3, Math.round(120 * v.total() / peak));
  }

  private proxyHeight(v: UsageSum): number {
    const total = this.barHeight(v);
    if (total <= 0 || v.proxy <= 0) {
      return 0;
    }
    return Math.min(total, Math.max(2, Math.round(total * v.proxy / v.total())));
  }

  private directHeight(v: UsageSum): number {
    return Math.max(0, this.barHeight(v) - this.proxyHeight(v));
  }

  private barRadius(v: UsageSum): number {
    // Thin bars keep a smaller corner, like usageBarRadius(width).
    return Math.max(2, Math.min(4, Math.round(this.barHeight(v) / 4)));
  }

  private barSpacing(): number {
    return this.period === 'week' ? 10 : 2;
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
    const key = this.revision.toString() + ':' + this.period + ':' + r.from().toString() + ':' +
      dim + ':' + this.wide.toString() + ':' + this.showAll.toString() + ':' + this.query;
    if (this.rankKey !== key) {
      this.cachedRanks = this.usage.ranking(dim, r.from(), r.to(), this.terms(), this.showAll || this.wide ? 0 : 12);
      this.rankPeak = this.largest(this.cachedRanks);
      this.rankKey = key;
    }
    return this.cachedRanks;
  }

  private nameCount(): number {
    const r: UsageRange = this.range();
    return this.usage.nameCount(this.dimension as UsageDimension, r.from(), r.to());
  }

  private sortedRows(): UsageRank[] {
    const column = this.sortColumn;
    const sign = this.ascending ? 1 : -1;
    return this.topRows().slice().sort((a: UsageRank, b: UsageRank) => {
      const diff = column === 0 ? this.shownName(a.name).localeCompare(this.shownName(b.name)) :
        column === 1 ? a.up - b.up : column === 2 ? a.down - b.down : a.total() - b.total();
      return sign * diff || a.name.localeCompare(b.name);
    });
  }

  @Builder
  trafficTable() {
    Row() {
      ForEach(Strings.current() === 'zh' ? ['名称', '上传', '下载', '合计'] : ['Name', 'Upload', 'Download', 'Total'],
        (label: string, i: number) => {
          Button(label + (this.sortColumn === i ? (this.ascending ? ' ↑' : ' ↓') : ''))
            .layoutWeight(i === 0 ? 2 : 1).fontSize(14).fontColor(this.theme.colors.primary)
            .backgroundColor(Color.Transparent)
            .onClick(() => {
              this.ascending = this.sortColumn === i ? !this.ascending : i === 0;
              this.sortColumn = i;
            })
        })
    }.width('100%')
    ForEach(this.sortedRows(), (rank: UsageRank) => {
      Row() {
        Text(this.shownName(rank.name)).layoutWeight(2).maxLines(2).fontColor(this.theme.colors.onSurface)
        ForEach([rank.up, rank.down, rank.total()], (count: number) => {
          Text(trafficText(count)).textAlign(TextAlign.Center).layoutWeight(1).fontSize(14)
            .fontColor(this.theme.colors.onSurface)
        }, (count: number, i: number) => i.toString() + ':' + count.toString())
      }.width('100%').padding(12)
      Divider().color(this.theme.colors.outlineVariant)
    }, (rank: UsageRank) => JSON.stringify(rank))
  }

  private largest(rows: UsageRank[]): number {
    let max = 1;
    for (const row of rows) {
      if (row.total() > max) {
        max = row.total();
      }
    }
    return max;
  }

  private progressWidth(row: UsageRank, largest: number): string {
    let pct = row.total() / largest * 100;
    if (pct < 2) {
      pct = 2;
    }
    if (pct > 100) {
      pct = 100;
    }
    return (Math.round(pct * 10) / 10).toString() + '%';
  }

  private periodOptions(): string[] {
    return [Strings.t(K.usageDay), Strings.t(K.usageWeek), Strings.t(K.usageMonth)];
  }

  private periodValues(): string[] {
    return ['day', 'week', 'month'];
  }

  private rangeName(): string {
    if (this.period === 'day') {
      if (this.pageOffset === 0) {
        return Strings.t(K.usageToday);
      }
      if (this.pageOffset === 1) {
        return Strings.t(K.usageYesterday);
      }
      return this.range().label();
    }
    if (this.period === 'week') {
      if (this.pageOffset === 0) {
        return Strings.t(K.usageThisWeek);
      }
      if (this.pageOffset === 1) {
        return Strings.t(K.usageLastWeek);
      }
      return this.range().label();
    }
    if (this.pageOffset === 0) {
      return Strings.t(K.usageThisMonth);
    }
    if (this.pageOffset === 1) {
      return Strings.t(K.usageLastMonth);
    }
    return this.range().label();
  }

  private rangeTitle(): string {
    return this.rangeName();
  }

  private barName(index: number): string {
    const range = this.range();
    const date = range.dateOfBar(index);
    if (range.period === 'day') {
      return range.label() + ' ' + index.toString() + ':00 – ' + (index + 1).toString() + ':00';
    }
    if (range.period === 'week') {
      const names = shortWeekdays(Strings.current());
      return monthDay(date) + ' ' + names[date.getDay() === 0 ? 6 : date.getDay() - 1];
    }
    return monthDay(date);
  }

  private headerTitle(): string {
    const idx = this.selectedIndex();
    if (idx >= 0) {
      return this.barName(idx);
    }
    return this.rangeTitle();
  }

  private headerSubtitle(): string {
    if (this.selectedIndex() >= 0) {
      return this.rangeTitle();
    }
    return this.range().label();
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

  private allLabel(): string {
    if (this.dimension === 'app') {
      return Strings.t(K.usageAllApps);
    }
    if (this.dimension === 'node') {
      return Strings.t(K.usageAllNodes);
    }
    return Strings.t(K.usageAllDomains);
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
      return index % 6 === 0 ? index.toString() : '';
    }
    if (this.period === 'week') {
      const date: Date = this.range().dateOfBar(index);
      if (usageDayOf(date) === usageDayOf(new Date())) {
        return Strings.t(K.usageToday);
      }
      const names: string[] = shortWeekdays(Strings.current());
      return names[date.getDay() === 0 ? 6 : date.getDay() - 1];
    }
    if (count <= 10) {
      return (index + 1).toString();
    }
    return index % 7 === 0 ? (index + 1).toString() : '';
  }

  private selectBar(index: number): void {
    if (this.bars()[index].total() <= 0) {
      return;
    }
    this.selectedBar = this.selectedBar === index ? -1 : index;
  }

  private toggleRecording(value: boolean): void {
    this.usage.setStatsOn(value);
  }

  private pickPeriod(value: string): void {
    this.period = value;
    this.pageOffset = 0;
    this.selectedBar = -1;
    this.showAll = false;
  }

  private pickDimension(value: string): void {
    this.dimension = value;
    this.showAll = false;
  }

  // ---- builders -------------------------------------------------------------

  @Builder
  chip(label: string, selected: boolean, value: string) {
    Button(label)
      .accessibilitySelected(selected)
      .height(36)
      .fontSize(this.theme.scaled(13))
      .fontWeight(selected ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(selected ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .margin({ right: 8, bottom: 8 })
      .borderRadius(18)
      .backgroundColor(selected ? this.theme.colors.primary : this.theme.colors.surface)
      .onClick(() => {
        this.pickDimension(value);
      })
  }

  @Builder
  barColumn(v: UsageSum, index: number) {
    Column() {
      if (v.total() > 0) {
        Column() {
          if (this.directHeight(v) > 0) {
            Column()
              .width('100%')
              .height(this.directHeight(v))
              .backgroundColor(series2Color(this.theme))
          }
          if (this.proxyHeight(v) > 0) {
            Column()
              .width('100%')
              .height(this.proxyHeight(v))
              .backgroundColor(this.theme.colors.primary)
          }
        }
        .width('100%')
        .height(this.barHeight(v))
        .borderRadius(this.barRadius(v))
        .clip(true)
      } else {
        Column()
          .width('100%')
          .height(3)
          .borderRadius(2)
          .backgroundColor(this.theme.colors.surfaceContainerHigh)
      }
    }
    .width('100%')
    .height(120)
    .justifyContent(FlexAlign.End)
    .layoutWeight(1)
    .padding({ left: this.barSpacing() / 2, right: this.barSpacing() / 2 })
    .backgroundColor(index === this.selectedIndex() ? this.theme.colors.surfaceContainer : '#00000000')
    .borderRadius(6)
    .onClick(() => {
      this.selectBar(index);
    })
  }

  @Builder
  rankRow(row: UsageRank, largest: number) {
    Row({ space: 10 }) {
      if (this.dimension === 'app') {
        RecordWell({ label: firstChar(this.shownName(row.name)), wellSize: 40, mono: false })
      }
      Column({ space: 7 }) {
        Row({ space: 10 }) {
          Text(this.shownName(row.name))
            .fontSize(this.theme.scaled(14))
            .fontWeight(row.name === '' && this.dimension !== 'app' ? FontWeight.Normal : FontWeight.Medium)
            .fontColor(row.name === '' && this.dimension !== 'app' ?
              this.theme.colors.onSurfaceVariant : this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(trafficText(row.total()))
            .fontSize(this.theme.scaled(13))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Stack({ alignContent: Alignment.Start }) {
          Column()
            .width('100%')
            .height(4)
            .borderRadius(2)
            .backgroundColor(this.theme.colors.surfaceContainer)
          Column()
            .width(this.progressWidth(row, largest))
            .height(4)
            .borderRadius(2)
            .backgroundColor(this.theme.colors.primary)
        }
        .width('100%')
        .height(4)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  chart() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(trafficText(this.maxBar()))
          .fontSize(this.theme.scaled(10))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
        Column()
          .height(1)
          .layoutWeight(1)
          .backgroundColor(this.theme.colors.outlineVariant)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row() {
        ForEach(this.bars(), (v: UsageSum, i: number) => {
          this.barColumn(v, i)
        }, (v: UsageSum, i: number) => this.period + ':' + this.pageOffset.toString() + ':' + i.toString() +
          ':' + v.up.toString() + ':' + v.down.toString() + ':' + v.proxy.toString() + ':' +
          this.maxBar().toString() + ':' + (i === this.selectedIndex() ? '1' : '0'))
      }
      .width('100%')
      .height(120)
      .alignItems(VerticalAlign.Bottom)

      Row() {
        ForEach(this.bars(), (v: UsageSum, i: number) => {
          Text(this.barLabel(i, this.bars().length))
            .fontSize(this.theme.scaled(10))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .textAlign(TextAlign.Center)
            .maxLines(1)
            .layoutWeight(1)
        }, (v: UsageSum, i: number) => 'lbl' + this.period + ':' + this.pageOffset.toString() + ':' +
          i.toString() + ':' + this.barLabel(i, this.bars().length))
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  summaryCard() {
    Column({ space: 14 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(this.headerTitle())
            .fontSize(this.theme.scaled(18))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Text(this.headerSubtitle())
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row({ space: 4 }) {
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph($r('sys.symbol.chevron_backward'))
              .fontSize(18)
              .fontColor([this.canGoPrev() ? this.theme.colors.onSurface : this.theme.colors.outlineVariant])
          }
          .accessibilityText(Strings.t(K.usagePrevious))
          .enabled(this.canGoPrev())
          .padding(0)
          .width(40)
          .height(40)
          .borderRadius(12)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            if (this.canGoPrev()) {
              this.pageOffset++;
              this.selectedBar = -1;
            }
          })
          Button({ type: ButtonType.Normal }) {
            SymbolGlyph($r('sys.symbol.chevron_forward'))
              .fontSize(18)
              .fontColor([this.canGoNext() ? this.theme.colors.onSurface : this.theme.colors.outlineVariant])
          }
          .accessibilityText(Strings.t(K.usageNext))
          .enabled(this.canGoNext())
          .padding(0)
          .width(40)
          .height(40)
          .borderRadius(12)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            if (this.canGoNext()) {
              this.pageOffset--;
              this.selectedBar = -1;
            }
          })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Row({ space: 14 }) {
        Column({ space: 4 }) {
          Text(trafficText(this.shownSum().total()))
            .fontSize(this.theme.scaled(30))
            .fontWeight(FontWeight.Bold)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 12 }) {
            Text('↓ ' + trafficText(this.shownSum().down))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
            Text('↑ ' + trafficText(this.shownSum().up))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        PercentRing({
          pct: this.shownSum().proxyPercent(),
          hasTraffic: this.shownSum().total() > 0,
          ringSize: 76
        })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      this.chart()

      Row({ space: 10 }) {
        Column() {
          FigureCardView({
            label: Strings.t(K.usageProxy),
            figure: trafficText(this.shownSum().proxy),
            dotColor: this.theme.colors.primary
          })
        }
        .layoutWeight(1)
        Column() {
          FigureCardView({
            label: Strings.t(K.direct),
            figure: trafficText(this.shownSum().direct),
            dotColor: series2Color(this.theme)
          })
        }
        .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(26)
    .backgroundColor(this.theme.colors.surface)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  rankingCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(this.dimLabel(this.dimension))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
        if (this.selectedIndex() >= 0) {
          Text(Strings.t(K.usageAllDay, [this.rangeTitle()]))
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width('100%')
      .padding({ left: 4, right: 4 })
      .alignItems(VerticalAlign.Center)

      Flex({ wrap: FlexWrap.Wrap }) {
        this.chip(Strings.t(K.usageApps), this.dimension === 'app', 'app')
        this.chip(Strings.t(K.usageDomains), this.dimension === 'domain', 'domain')
        this.chip(Strings.t(K.usageHosts), this.dimension === 'host', 'host')
        this.chip(Strings.t(K.usageNodes), this.dimension === 'node', 'node')
      }
      .width('100%')

      SearchField({
        text: this.query,
        placeholder: Strings.t(K.search),
        onTextChange: (value: string) => {
          this.query = value;
          this.showAll = false;
        }
      })

      Column() {
        if (this.topRows().length === 0) {
          EmptyHint({
            title: this.usage.recorded() ? Strings.t(K.usageNoTraffic) : Strings.t(K.usageNotRecording),
            description: ''
          })
        } else {
          if (this.wide) {
            this.trafficTable()
          } else {
          ForEach(this.topRows(), (row: UsageRank, index: number) => {
            this.rankRow(row, this.rankPeak)
          }, (row: UsageRank, index: number) => this.dimension + ':' + this.period + ':' +
            this.pageOffset.toString() + ':' + this.query + ':' + row.name + ':' +
            row.up.toString() + ':' + row.down.toString() + ':' + this.rankPeak.toString() + ':' + this.showAll.toString())
          }
          if (!this.wide && !this.showAll && this.terms().length === 0 && this.nameCount() > this.topRows().length) {
            Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5).margin({ left: 14, right: 14 })
            Button({ type: ButtonType.Normal }) {
              Row({ space: 8 }) {
                Text(this.allLabel())
                  .fontSize(this.theme.scaled(14))
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .layoutWeight(1)
                Text(this.nameCount().toString())
                  .fontSize(this.theme.scaled(13))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                SymbolGlyph($r('sys.symbol.chevron_forward'))
                  .fontSize(16)
                  .fontColor([this.theme.colors.onSurfaceVariant])
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            .accessibilityText(this.allLabel() + ' ' + this.nameCount().toString())
            .width('100%')
            .constraintSize({ minHeight: 44 })
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .backgroundColor(Color.Transparent)
            .borderRadius(16)
            .onClick(() => {
              this.showAll = true;
            })
          }
        }
      }
      .onAreaChange((_old: Area, area: Area) => {
        this.wide = Number(area.width) >= 620;
      })
      .width('100%')
      .padding({ top: 2, bottom: 2 })
      .borderRadius(26)
      .backgroundColor(this.theme.colors.surface)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // ---- recording switch + state ----
        Row({ space: 10 }) {
          Column({ space: 3 }) {
            Text(this.recording ? Strings.t(K.coreRunning) : Strings.t(K.usageNotRecording))
              .fontSize(this.theme.scaled(14))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.recording ? this.theme.colors.onSurface : this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
            if (!this.recording) {
              Text(Strings.t(K.usageOffDesc))
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .maxLines(3)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.recording })
            .selectedColor(this.theme.colors.primary)
            .switchPointColor(this.theme.colors.onPrimary)
            .onChange((value: boolean) => {
              if (value !== this.recording) {
                this.toggleRecording(value);
              }
            })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .borderRadius(26)
        .backgroundColor(this.theme.colors.surface)
        .alignItems(VerticalAlign.Center)

        SegmentedControl({
          options: this.periodOptions(),
          values: this.periodValues(),
          selected: this.period,
          onSelect: (value: string) => {
            this.pickPeriod(value);
          }
        })

        this.summaryCard()

        this.rankingCard()

        // ---- recent days (today card detail) ----
        Column({ space: 4 }) {
          Text(Strings.t(K.usageWeek))
            .fontSize(this.theme.scaled(12))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 4, top: 2, bottom: 4 })
          ForEach(this.recentDays(), (v: UsageSum, i: number) => {
            Row({ space: 8 }) {
              Text(usageDayOf(new Date(Date.now() - (6 - i) * 24 * 3600 * 1000)).toString())
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .layoutWeight(1)
              Text('↑ ' + trafficText(v.up))
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
              Text('↓ ' + trafficText(v.down))
                .fontSize(this.theme.scaled(12))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .alignItems(VerticalAlign.Center)
          }, (v: UsageSum, i: number) => 'recent' + i.toString() + ':' + v.up.toString() + ':' + v.down.toString())
        }
        .width('100%')
        .padding({ top: 12, bottom: 10, left: 4, right: 4 })
        .borderRadius(26)
        .backgroundColor(this.theme.colors.surface)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 28 })
      .alignItems(HorizontalAlign.Start)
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
