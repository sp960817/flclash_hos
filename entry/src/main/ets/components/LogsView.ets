/**
 * Logs — FlClash v0.9.7 views/logs.dart on HarmonyOS.
 *
 * Live `log.watch {level?, ignoreLogLevel?}` stream (ConcordCore.onLog →
 * AppStore.logs, LogEntry {level, time, text}), level chips
 * (all / debug / info / warning / error), search, clear, tap to open the
 * log detail sheet with the full payload and copy an entry (pasteboard).
 *
 * Level chips re-open the stream: the core's log.watch takes `level` (entries
 * below it are left out) and `ignoreLogLevel: true` so the chip alone filters
 * regardless of the profile's `log-level` (concord schema LogWatchParams).
 * Leaving the page restores the default stream.
 */
import { LiveListSource } from './requests/LiveListSource';
import { AppStore } from '../services/AppStore';
import { LogItem, pad2 } from '../services/Models';
import { ThemeManager, ThemeSnapshot } from '../services/ThemeManager';
import { Strings, K } from '../services/Strings';
import { RequestsApi, requestsErrorText } from '../services/RequestsApi';
import { SearchField } from './common/SearchField';
import { EmptyState } from './common/EmptyState';
import { Card } from './common/Card';
import { clockHmsMs, copyText } from './requests/Format';

const LEVEL_ALL: string = 'all';
const LEVELS: string[] = ['debug', 'info', 'warning', 'error'];
const MAX_ROWS: number = 300;

@Component
export struct LogsView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @StorageProp('appForeground') @Watch('resumeLogs') foreground: boolean = true;
  @State count: number = 0;
  @State hasLogs: boolean = false;
  @State coreState: string = '';
  @State level: string = LEVEL_ALL;
  @State query: string = '';
  @State busy: boolean = false;
  @State copiedKey: string = '';
  @State lastError: string = '';
  @State detailVisible: boolean = false;
  @State detailTime: number = 0;
  @State detailLevel: string = '';
  @State detailText: string = '';
  @State detailCopied: boolean = false;
  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;

  private source: LiveListSource<LogItem> = new LiveListSource<LogItem>();
  private keys: Map<LogItem, string> = new Map<LogItem, string>();
  private nextId: number = 0;
  private head: LogItem | undefined = undefined;
  private pending: number = -1;

  aboutToAppear(): void {
    this.unsub = this.store.subscribe(() => {
      if (!this.foreground) {
        return;
      }
      this.coreState = this.store.coreState;
      if (this.pending === -1 && this.head !== this.store.logs[0]) {
        this.pending = setTimeout(() => {
          this.pending = -1;
          this.refreshRows();
        }, 120);
      }
    }, ['logs', 'core']);
    this.refreshRows();
  }

  private resumeLogs(): void {
    this.cancelRefresh();
    if (this.foreground && this.unsub !== null) {
      this.refreshRows();
    }
  }

  private cancelRefresh(): void {
    if (this.pending !== -1) {
      clearTimeout(this.pending);
      this.pending = -1;
    }
  }

  aboutToDisappear(): void {
    this.cancelRefresh();
    this.busy = false;
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
    if (this.level !== LEVEL_ALL) {
      this.level = LEVEL_ALL;
      RequestsApi.restoreLogs().catch(() => {
        // next refreshAll / LogsView visit re-opens the default stream
      });
    }
  }

  private async pickLevel(lv: string): Promise<void> {
    if (this.busy || lv === this.level) {
      return;
    }
    this.busy = true;
    const subscription = this.unsub;
    this.level = lv;
    this.refreshRows();
    this.detailVisible = false;
    try {
      await RequestsApi.watchLogs(lv === LEVEL_ALL ? '' : lv, lv !== LEVEL_ALL);
      if (this.unsub !== subscription) {
        return;
      }
      this.store.logs = [];
      this.refreshRows();
      this.store.notify();
      this.lastError = '';
    } catch (err) {
      if (this.unsub !== subscription) {
        return;
      }
      this.lastError = requestsErrorText(err as Object);
    }
    this.busy = false;
  }

  private async clearLogs(): Promise<void> {
    this.store.logs = [];
    this.refreshRows();
    this.detailVisible = false;
    this.store.notify();
  }

  private levelOptions(): string[] {
    return ['all'].concat(LEVELS);
  }

  private levelLabel(lv: string): string {
    if (lv === LEVEL_ALL) {
      return Strings.t(K.connectionsAll);
    }
    return lv.toLowerCase();
  }

  private tint(hex: string, alpha: string): string {
    return hex.length === 7 ? '#' + alpha + hex.substring(1) : hex;
  }

  private levelToneText(lv: string): string {
    if (lv === 'error') {
      return this.theme.colors.error;
    }
    if (lv === 'warning') {
      return this.theme.colors.warning;
    }
    return this.theme.colors.onSurfaceVariant;
  }

  private levelToneBg(lv: string): string {
    if (lv === 'error') {
      return this.tint(this.theme.colors.error, '1F');
    }
    if (lv === 'warning') {
      return this.tint(this.theme.colors.warning, '1F');
    }
    return this.theme.colors.surfaceContainer;
  }

  private refreshRows(): void {
    this.cancelRefresh();
    this.coreState = this.store.coreState;
    this.head = this.store.logs[0];
    this.hasLogs = this.store.logs.length > 0;
    // AppStore prepends immutable items. Preserve identity even for identical messages in the same ms.
    const keys = new Map<LogItem, string>();
    const q = this.query.trim().toLowerCase();
    const out: LogItem[] = [];
    const src = this.store.logs;
    for (let i = 0; i < src.length && out.length < MAX_ROWS; i++) {
      const l = src[i];
      if (this.level !== LEVEL_ALL && l.level !== this.level) {
        continue;
      }
      if (q !== '' && l.text.toLowerCase().indexOf(q) < 0) {
        continue;
      }
      keys.set(l, this.keys.get(l) ?? (++this.nextId).toString());
      out.push(l);
    }
    this.keys = keys;
    this.count = out.length;
    this.source.replace(out);
  }

  private coreHint(): string {
    return this.coreState === 'connected' ? '' : Strings.t(K.logs) + ': ' + this.coreState;
  }

  private keyOf(item: LogItem): string {
    return this.keys.get(item) ?? '';
  }

  private copyLine(item: LogItem): string {
    return this.fullDateTime(item.time) + ' [' + item.level + '] ' + item.text;
  }

  /** FlClash `DateTime.showFull`: local `yyyy-MM-dd HH:mm:ss`. */
  private fullDateTime(ms: number): string {
    if (!isFinite(ms) || ms <= 0) {
      return '-';
    }
    const d = new Date(ms);
    return d.getFullYear().toString() + '-' + pad2(d.getMonth() + 1) + '-' + pad2(d.getDate()) + ' ' +
      pad2(d.getHours()) + ':' + pad2(d.getMinutes()) + ':' + pad2(d.getSeconds());
  }

  private copyDetail(): void {
    const ok = copyText(this.fullDateTime(this.detailTime) + ' [' + this.detailLevel + '] ' + this.detailText);
    this.detailCopied = ok;
  }

  private openDetail(item: LogItem): void {
    this.detailTime = item.time;
    this.detailLevel = item.level;
    this.detailText = item.text;
    this.detailCopied = false;
    this.detailVisible = true;
  }

  @Builder
  levelChip(lv: string) {
    Button(this.levelLabel(lv))
      .height(36)
      .enabled(!this.busy)
      .fontSize(this.theme.scaled(13))
      .fontWeight(this.level === lv ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.level === lv ? this.theme.colors.onPrimary
        : (lv === 'error' || lv === 'warning' ? this.levelToneText(lv) : this.theme.colors.onSurfaceVariant))
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .borderRadius(18)
      .backgroundColor(this.level === lv ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
      .onClick(() => {
        this.pickLevel(lv).catch(() => {
          // lastError is set by pickLevel
        });
      })
  }

  @Builder
  logRow(item: LogItem) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(clockHmsMs(item.time))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
        Text(this.levelLabel(item.level))
          .fontSize(this.theme.scaled(11))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.levelToneText(item.level))
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(6)
          .backgroundColor(this.levelToneBg(item.level))
        Blank()
        Text(this.copiedKey === this.keyOf(item) ? Strings.t(K.copySuccess) : Strings.t(K.copy))
          .fontSize(this.theme.scaled(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .onClick(() => {
            const ok = copyText(this.copyLine(item));
            this.copiedKey = ok ? this.keyOf(item) : '';
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(item.text)
        .fontSize(this.theme.scaled(14))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(20))
        .copyOption(CopyOptions.LocalDevice)
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(16)
    .backgroundColor(this.theme.colors.surface)
    .onClick(() => {
      this.openDetail(item);
    })
  }

  @Builder
  detailRow(label: string, value: string) {
    Row({ space: 12 }) {
      Text(label)
        .fontSize(this.theme.scaled(13))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('34%')
      Text(value)
        .fontSize(this.theme.scaled(14))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  detailContent() {
    Column({ space: 10 }) {
      Text(Strings.t(K.basicInfo))
        .fontSize(this.theme.scaled(13))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.primary)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
      Card({ inset: 12 }) {
        Column({ space: 10 }) {
          this.detailRow(Strings.t(K.time), this.fullDateTime(this.detailTime))
          this.detailRow(Strings.t(K.logLevel), this.detailLevel.toLowerCase())
        }
        .width('100%')
      }

      Text(Strings.t(K.content))
        .fontSize(this.theme.scaled(13))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.primary)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .margin({ top: 4 })
      Card({ inset: 12 }) {
        Text(this.detailText)
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(22))
          .copyOption(CopyOptions.LocalDevice)
          .width('100%')
      }
    }
    .width('100%')
    .padding({ top: 4 })
  }

  @Builder
  detailHeaderAction(icon: Resource, label: string, onTap: () => void) {
    Button({ type: ButtonType.Circle }) {
      Image(icon)
        .width(20)
        .height(20)
        .fillColor(this.theme.colors.onSurfaceVariant)
        .objectFit(ImageFit.Contain)
    }
    .accessibilityText(label)
    .width(40)
    .height(40)
    .padding(0)
    .borderRadius(20)
    .backgroundColor(this.theme.colors.surfaceContainer)
    .onClick(() => {
      onTap();
    })
  }

  @Builder
  detailSheet() {
    if (this.detailVisible) {
      Stack({ alignContent: Alignment.Bottom }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(this.theme.colors.scrim)
          .onClick(() => {
            this.detailVisible = false;
          })

        Column() {
          Row() {
            this.detailHeaderAction($r('app.media.ic_close'), Strings.t(K.close), () => {
              this.detailVisible = false;
            })
            Text(Strings.t(K.details, [Strings.t(K.log)]))
              .fontSize(this.theme.scaled(17))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
            this.detailHeaderAction(this.detailCopied ? $r('app.media.ic_check') : $r('app.media.ic_copy'), Strings.t(K.copy), () => {
              this.copyDetail();
            })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 10, bottom: 8 })
          .alignItems(VerticalAlign.Center)

          Scroll() {
            Column() {
              this.detailContent()
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 4, bottom: 24 })
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
        }
        .width('100%')
        .height('86%')
        .borderRadius({ topLeft: 26, topRight: 26 })
        .backgroundColor(this.theme.colors.surface)
        .shadow({ radius: 24, color: '#33000000', offsetY: -4 })
        .onClick(() => {
          // swallow scrim clicks
        })
      }
      .width('100%')
      .height('100%')
    }
  }

  build() {
    Stack() {
      Column() {
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.levelOptions(), (lv: string) => {
              this.levelChip(lv)
            }, (lv: string) => lv)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .padding({ top: 8, bottom: 4 })

        Row({ space: 8 }) {
          Row() {
            SearchField({
              text: this.query,
              placeholder: Strings.t(K.search),
              onTextChange: (v: string) => {
                this.query = v;
                this.refreshRows();
              }
            })
          }
          .layoutWeight(1)

          Text(this.count.toString())
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
          Button(Strings.t(K.clearAll))
            .height(36)
            .backgroundColor(this.levelToneBg('error'))
            .fontSize(this.theme.scaled(13))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 8, right: 8, top: 8, bottom: 8 })
            .enabled(this.hasLogs)
            .onClick(() => {
              this.clearLogs().catch(() => {
                // nothing to report
              });
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 4 })
        .alignItems(VerticalAlign.Center)

        if (this.lastError !== '') {
          Text(this.lastError)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 16, right: 16, top: 2, bottom: 2 })
        }
        if (this.coreHint() !== '') {
          Text(this.coreHint())
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 16, right: 16, top: 2, bottom: 2 })
        }

        if (this.count === 0) {
          Column() {
            EmptyState({
              title: Strings.t(K.nullTip, [Strings.t(K.logs)]),
              icon: $r('app.media.ic_logs')
            })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          List({ space: 8 }) {
            LazyForEach(this.source, (item: LogItem) => {
              ListItem() {
                this.logRow(item)
              }
            }, (item: LogItem) => this.keyOf(item))
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 16, right: 16, top: 4, bottom: 16 })
          .scrollBar(BarState.Auto)
        }
      }
      .width('100%')
      .height('100%')

      this.detailSheet()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
