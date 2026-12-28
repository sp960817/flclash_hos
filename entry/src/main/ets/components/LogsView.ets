/**
 * Logs — FlClash v0.9.7 views/logs.dart on HarmonyOS.
 *
 * Live `log.watch {level?, ignoreLogLevel?}` stream (ConcordCore.onLog →
 * AppStore.logs, LogEntry {level, time, text}), level chips
 * (all / debug / info / warning / error), search, clear, tap to expand the
 * full payload and copy an entry (pasteboard).
 *
 * Level chips re-open the stream: the core's log.watch takes `level` (entries
 * below it are left out) and `ignoreLogLevel: true` so the chip alone filters
 * regardless of the profile's `log-level` (concord schema LogWatchParams).
 * Leaving the page restores the default stream.
 */
import { AppStore } from '../services/AppStore';
import { LogItem } from '../services/Models';
import { ThemeManager, ThemeSnapshot } from '../services/ThemeManager';
import { Strings, K } from '../services/Strings';
import { RequestsApi, requestsErrorText } from '../services/RequestsApi';
import { SearchField } from './common/SearchField';
import { clamp, clockHmsMs, copyText } from './requests/Format';

const LEVEL_ALL: string = 'all';
const LEVELS: string[] = ['debug', 'info', 'warning', 'error'];
const MAX_ROWS: number = 300;

@Component
export struct LogsView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State rev: number = 0;
  @State level: string = LEVEL_ALL;
  @State query: string = '';
  @State expandedKey: string = '';
  @State busy: boolean = false;
  @State copiedKey: string = '';
  @State lastError: string = '';
  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.unsub = this.store.subscribe(() => {
      this.rev++;
    });
  }

  aboutToDisappear(): void {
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
    this.level = lv;
    this.expandedKey = '';
    try {
      await RequestsApi.watchLogs(lv === LEVEL_ALL ? '' : lv, lv !== LEVEL_ALL);
      this.store.logs = [];
      this.store.notify();
      this.lastError = '';
    } catch (err) {
      this.lastError = requestsErrorText(err as Object);
    }
    this.busy = false;
  }

  private async clearLogs(): Promise<void> {
    this.store.logs = [];
    this.expandedKey = '';
    this.store.notify();
  }

  private levelOptions(): string[] {
    return ['all'].concat(LEVELS);
  }

  private levelLabel(lv: string): string {
    if (lv === LEVEL_ALL) {
      return Strings.t(K.connectionsAll);
    }
    return lv.toUpperCase();
  }

  private levelColor(lv: string): string {
    if (lv === 'error') {
      return this.theme.colors.error;
    }
    if (lv === 'warning') {
      return this.theme.colors.warning;
    }
    if (lv === 'debug') {
      return this.theme.colors.outline;
    }
    return this.theme.colors.primary;
  }

  private rows(): LogItem[] {
    if (this.rev < 0) {
      return [];
    }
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
      out.push(l);
    }
    return out;
  }

  /** '' while connected; otherwise the core session state (rev-tracked). */
  private coreHint(): string {
    if (this.rev < 0) {
      return '';
    }
    if (this.store.coreState === 'connected') {
      return '';
    }
    return Strings.t(K.logs) + ': ' + this.store.coreState;
  }

  private keyOf(item: LogItem): string {
    return item.time.toString() + '|' + item.level + '|' + item.text.length.toString() + '|' + item.text.substring(0, 24);
  }

  private copyLine(item: LogItem): string {
    return clockHmsMs(item.time) + ' [' + item.level + '] ' + item.text;
  }

  @Builder
  levelChip(lv: string) {
    Text(this.levelLabel(lv))
      .fontSize(11)
      .fontWeight(this.level === lv ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.level === lv ? this.theme.colors.onPrimary : this.levelColor(lv))
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 11, right: 11, top: 6, bottom: 6 })
      .borderRadius(14)
      .backgroundColor(this.level === lv ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
      .onClick(() => {
        this.pickLevel(lv).catch(() => {
          // lastError is set by pickLevel
        });
      })
  }

  @Builder
  logRow(item: LogItem) {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Text(clockHmsMs(item.time))
          .fontSize(11)
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
        Text(item.level.toUpperCase())
          .fontSize(10)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.levelColor(item.level))
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .borderRadius(5)
          .backgroundColor(this.theme.colors.surfaceContainer)
        Blank()
        Text(this.copiedKey === this.keyOf(item) ? Strings.t(K.copySuccess) : Strings.t(K.copy))
          .fontSize(11)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .onClick(() => {
            const ok = copyText(this.copyLine(item));
            this.copiedKey = ok ? this.keyOf(item) : '';
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.expandedKey === this.keyOf(item) ? item.text : clamp(item.text, 400))
        .fontSize(11)
        .fontColor(this.levelColor(item.level) === this.theme.colors.primary ? this.theme.colors.onSurface : this.levelColor(item.level))
        .fontFamily(this.theme.fontFamily)
        .copyOption(CopyOptions.LocalDevice)
        .maxLines(this.expandedKey === this.keyOf(item) ? 200 : 2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .width('100%')
    .padding(10)
    .borderRadius(10)
    .backgroundColor(this.theme.colors.surface)
    .onClick(() => {
      const k = this.keyOf(item);
      this.expandedKey = this.expandedKey === k ? '' : k;
    })
  }

  build() {
    Column() {
      if (this.rev >= 0) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.levelOptions(), (lv: string) => {
              this.levelChip(lv)
            }, (lv: string) => lv)
            Text(Strings.t(K.clearData))
              .fontSize(11)
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
              .padding({ left: 11, right: 11, top: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(this.theme.colors.surfaceContainer)
              .onClick(() => {
                this.clearLogs().catch(() => {
                  // nothing to report
                });
              })
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .padding({ left: 14, right: 14, top: 8 })

        Row({ space: 6 }) {
          Row() {
            SearchField({
              text: this.query,
              placeholder: Strings.t(K.search),
              onTextChange: (v: string) => {
                this.query = v;
              }
            })
          }
          .layoutWeight(1)
          Text(this.rows().length.toString())
            .fontSize(11)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 8, bottom: 4 })
        .alignItems(VerticalAlign.Center)

        if (this.lastError !== '') {
          Text(this.lastError)
            .fontSize(11)
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 16, right: 16, top: 2, bottom: 2 })
        }
        if (this.coreHint() !== '') {
          Text(this.coreHint())
            .fontSize(11)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 16, right: 16, top: 2, bottom: 2 })
        }

        if (this.rows().length === 0) {
          Text(Strings.t(K.noData))
            .fontSize(this.theme.scaled(14))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 16, right: 16, top: 24 })
            .layoutWeight(1)
        } else {
          List({ space: 4 }) {
            ForEach(this.rows(), (item: LogItem, index: number) => {
              ListItem() {
                this.logRow(item)
              }
            }, (item: LogItem, index: number) => this.keyOf(item) + '#' + index.toString())
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 14, right: 14, top: 4, bottom: 16 })
          .scrollBar(BarState.Auto)
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
