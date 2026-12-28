/**
 * Shared record-style UI primitives for FlClash v0.9.7 parity (requests,
 * connections, DNS, MITM exchanges, usage):
 *   - RecordWell / LabelWell     (widgets/record.dart LabelWell)
 *   - ToneLabel                  (TonalChip + enum RecordTone)
 *   - SectionCard                (generateSection: ListHeader + grouped card)
 *   - DetailRowView              (record.dart DetailRow, side / stacked)
 *   - FigureCardView             (record.dart FigureCard)
 *   - TimingCardView             (mitm_timing.dart TimingCard)
 *   - EmptyHint                  (NullStatus)
 * plus palette helpers (RecordTone containers, HTTP status tones) and the
 * small label / lifetime / minute formatters shared by these screens.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { pad2 } from '../../services/Models';

/** '#RRGGBB' + alpha byte -> '#AARRGGBB' (theme colors are always #RRGGBB). */
export function withAlpha(hex: string, alphaHex: string): string {
  if (hex.length === 7 && hex.charAt(0) === '#') {
    return '#' + alphaHex + hex.substring(1);
  }
  return hex;
}

/** RecordTone label container (`labelContainerColor` in enum.dart). */
export function toneBg(theme: ThemeSnapshot, tone: string): string {
  if (tone === 'success') {
    return withAlpha(theme.colors.success, '26');
  }
  if (tone === 'warning') {
    return withAlpha(theme.colors.warning, '26');
  }
  if (tone === 'error') {
    return withAlpha(theme.colors.error, '26');
  }
  return theme.colors.surfaceContainer;
}

/** RecordTone label foreground (`labelColor` in enum.dart). */
export function toneFg(theme: ThemeSnapshot, tone: string): string {
  if (tone === 'success') {
    return theme.colors.success;
  }
  if (tone === 'warning') {
    return theme.colors.warning;
  }
  if (tone === 'error') {
    return theme.colors.error;
  }
  return theme.colors.onSurfaceVariant;
}

/** Secondary chart series: primary at 45% over the card (DashboardColors.series2). */
export function series2Color(theme: ThemeSnapshot): string {
  return withAlpha(theme.colors.primary, '73');
}

/** HTTP status tone (mitm_texts.dart httpStatusTone). */
export function httpStatusTone(status: number): string {
  if (status >= 400) {
    return 'error';
  }
  if (status >= 200 && status < 300) {
    return 'success';
  }
  return 'neutral';
}

export function httpStatusColor(theme: ThemeSnapshot, status: number): string {
  if (status >= 400) {
    return theme.colors.error;
  }
  if (status >= 200 && status < 300) {
    return theme.colors.success;
  }
  if (status > 0) {
    return theme.colors.onSurfaceVariant;
  }
  return theme.colors.onSurfaceVariant;
}

/** '12 ms' / '1.2 s' (mitm_texts.dart httpMillisText). */
export function millisText(milliseconds: number): string {
  if (!isFinite(milliseconds) || milliseconds <= 0) {
    return '0 ms';
  }
  if (milliseconds < 1000) {
    return Math.round(milliseconds).toString() + ' ms';
  }
  return (milliseconds / 1000).toFixed(1) + ' s';
}

/** Connection lifetime: '12 s' / '4.2 min' / '1.1 h' (trackerDurationText). */
export function lifetimeText(ms: number): string {
  if (!isFinite(ms) || ms <= 0) {
    return '0 s';
  }
  const seconds: number = Math.floor(ms / 1000);
  if (seconds < 60) {
    return seconds.toString() + ' s';
  }
  const minutes: number = seconds / 60;
  if (minutes < 60) {
    return (minutes < 10 ? minutes.toFixed(1) : Math.round(minutes).toString()) + ' min';
  }
  return (minutes / 60).toFixed(1) + ' h';
}

/** First character of a label, uppercased (for app / host wells). */
export function initialOf(text: string): string {
  const s: string = text.trim();
  if (s === '') {
    return '?';
  }
  return s.charAt(0).toUpperCase();
}

/** Minute bucket for record list grouping. */
export function minuteKey(ms: number): number {
  return Math.floor(ms / 60000);
}

/** 'HH:mm' today, 'MM-DD HH:mm' otherwise (recordMinuteLabel). */
export function minuteLabel(ms: number): string {
  if (!isFinite(ms) || ms <= 0) {
    return '';
  }
  const d: Date = new Date(ms);
  const today: Date = new Date();
  const time: string = pad2(d.getHours()) + ':' + pad2(d.getMinutes());
  if (d.getFullYear() === today.getFullYear() && d.getMonth() === today.getMonth() &&
    d.getDate() === today.getDate()) {
    return time;
  }
  return pad2(d.getMonth() + 1) + '-' + pad2(d.getDate()) + ' ' + time;
}

/** A short label set in an inset rounded well (LabelWell / InsetWell). */
@Component
export struct RecordWell {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop label: string = '';
  @Prop wellSize: number = 40;
  @Prop mono: boolean = true;

  private labelSize(): number {
    const n: number = this.label.length;
    if (this.wellSize >= 48) {
      if (n <= 3) {
        return 17;
      }
      if (n === 4) {
        return 15;
      }
      return 12;
    }
    if (n <= 3) {
      return 14;
    }
    if (n === 4) {
      return 12;
    }
    return 10;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Text(this.label)
        .fontSize(this.theme.scaled(this.labelSize()))
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.mono ? 'monospace' : this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
    }
    .width(this.wellSize)
    .height(this.wellSize)
    .padding(2)
    .borderRadius(Math.round(this.wellSize * 0.3))
    .backgroundColor(this.theme.colors.surfaceContainer)
    .clip(true)
  }
}

/** Tonal chip label (RecordLabel / TonalChip). */
@Component
export struct ToneLabel {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop label: string = '';
  @Prop tone: string = 'neutral';

  build() {
    Text(this.label)
      .fontSize(this.theme.scaled(11))
      .fontWeight(FontWeight.Medium)
      .fontColor(toneFg(this.theme, this.tone))
      .fontFamily(this.theme.fontFamily)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .padding({ left: 7, right: 7, top: 2, bottom: 2 })
      .borderRadius(999)
      .backgroundColor(toneBg(this.theme, this.tone))
  }
}

/** Section title + grouped surface card (generateSection / ListHeader). */
@Component
export struct SectionCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop caption: string = '';
  @BuilderParam content: () => void = this.empty;

  @Builder
  empty() {
  }

  build() {
    Column() {
      if (this.title !== '' || this.caption !== '') {
        Row({ space: 8 }) {
          if (this.title !== '') {
            Text(this.title)
              .fontSize(this.theme.scaled(13))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          if (this.caption !== '') {
            Text(this.caption)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width('100%')
        .padding({ left: 4, right: 4, top: 14, bottom: 6 })
        .alignItems(VerticalAlign.Center)
      }
      Column() {
        this.content()
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ top: 2, bottom: 2 })
      .borderRadius(26)
      .backgroundColor(this.theme.colors.surface)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

/** Detail field row: muted label, value value (side by side or stacked). */
@Component
export struct DetailRowView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop danger: boolean = false;
  @Prop mono: boolean = false;
  @Prop stacked: boolean = false;
  @Prop copyable: boolean = true;
  @Prop valueColor: string = '';

  private fg(): string {
    if (this.danger) {
      return this.theme.colors.error;
    }
    if (this.valueColor !== '') {
      return this.valueColor;
    }
    return this.theme.colors.onSurface;
  }

  build() {
    if (this.stacked) {
      Column({ space: 3 }) {
        Text(this.label)
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.value === '' ? '-' : this.value)
          .fontSize(this.theme.scaled(15))
          .fontColor(this.fg())
          .fontFamily(this.mono ? 'monospace' : this.theme.fontFamily)
          .copyOption(CopyOptions.LocalDevice)
          .maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 14, right: 14, top: 9, bottom: 9 })
    } else {
      Row({ space: 12 }) {
        Text(this.label)
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .constraintSize({ maxWidth: '42%' })
        Text(this.value === '' ? '-' : this.value)
          .fontSize(this.theme.scaled(15))
          .fontColor(this.fg())
          .fontFamily(this.mono ? 'monospace' : this.theme.fontFamily)
          .copyOption(CopyOptions.LocalDevice)
          .textAlign(TextAlign.End)
          .maxLines(this.copyable ? 3 : 1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      .padding({ left: 14, right: 14, top: 9, bottom: 9 })
    }
  }
}

/** Small figure card with optional leading color dot (FigureCard). */
@Component
export struct FigureCardView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop label: string = '';
  @Prop figure: string = '';
  @Prop dotColor: string = '';
  @Prop caption: string = '';

  build() {
    Column({ space: 3 }) {
      Row({ space: 6 }) {
        if (this.dotColor !== '') {
          Column()
            .width(8)
            .height(8)
            .borderRadius(4)
            .backgroundColor(this.dotColor)
        }
        Text(this.label)
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.figure)
        .fontSize(this.theme.scaled(17))
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.caption !== '') {
        Text(this.caption)
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(12)
    .borderRadius(16)
    .backgroundColor(this.theme.colors.surfaceContainer)
  }
}

/** Request timing card: total figure, waiting/receiving split bar (TimingCard). */
@Component
export struct TimingCardView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop waiting: number = 0;
  @Prop total: number = 0;

  private waitMs(): number {
    if (!isFinite(this.waiting) || this.waiting < 0) {
      return 0;
    }
    return Math.min(this.waiting, Math.max(this.total, 0));
  }

  private recvMs(): number {
    return Math.max(Math.max(this.total, 0) - this.waitMs(), 0);
  }

  private waitColor(): string {
    return withAlpha(this.theme.colors.primary, '61');
  }

  @Builder
  legend(color: string, label: string, ms: number) {
    Row({ space: 5 }) {
      Column()
        .width(6)
        .height(6)
        .borderRadius(3)
        .backgroundColor(color)
      Text(label + ' ' + millisText(ms))
        .fontSize(this.theme.scaled(11))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
    }
    .alignItems(VerticalAlign.Center)
    .margin({ right: 14, bottom: 2 })
  }

  build() {
    Column({ space: 4 }) {
      Text(Strings.t(K.total))
        .fontSize(this.theme.scaled(11))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
      Text(millisText(this.total))
        .fontSize(this.theme.scaled(17))
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
      Row({ space: 2 }) {
        if (this.waitMs() > 0) {
          Rect()
            .height(6)
            .radius(3)
            .fill(this.waitColor())
            .layoutWeight(Math.max(Math.round(this.waitMs()), 1))
        }
        if (this.recvMs() > 0) {
          Rect()
            .height(6)
            .radius(3)
            .fill(this.theme.colors.primary)
            .layoutWeight(Math.max(Math.round(this.recvMs()), 1))
        }
      }
      .width('100%')
      .padding({ top: 6, bottom: 4 })
      Flex({ wrap: FlexWrap.Wrap }) {
        this.legend(this.waitColor(), Strings.t(K.httpWaiting), this.waitMs())
        this.legend(this.theme.colors.primary, Strings.t(K.httpReceiving), this.recvMs())
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(12)
    .borderRadius(16)
    .backgroundColor(this.theme.colors.surfaceContainer)
  }
}

/** Centered empty / hint state (NullStatus). */
@Component
export struct EmptyHint {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop title: string = '';
  @Prop description: string = '';
  icon: Resource | null = null;

  build() {
    Column({ space: 8 }) {
      if (this.icon !== null) {
        Image(this.icon)
          .width(42)
          .height(42)
          .fillColor(this.theme.colors.outlineVariant)
          .objectFit(ImageFit.Contain)
      }
      Text(this.title)
        .fontSize(this.theme.scaled(15))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .textAlign(TextAlign.Center)
      if (this.description !== '') {
        Text(this.description)
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .padding({ left: 32, right: 32, top: 36, bottom: 36 })
    .alignItems(HorizontalAlign.Center)
  }
}

/** Tonal banner used for errors / notices / warnings. */
@Component
export struct NoticeBanner {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop text: string = '';
  @Prop tone: string = 'neutral';

  build() {
    Row({ space: 8 }) {
      Text(this.text)
        .fontSize(this.theme.scaled(12))
        .fontColor(toneFg(this.theme, this.tone))
        .fontFamily(this.theme.fontFamily)
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 9, bottom: 9 })
    .borderRadius(14)
    .backgroundColor(toneBg(this.theme, this.tone))
  }
}
