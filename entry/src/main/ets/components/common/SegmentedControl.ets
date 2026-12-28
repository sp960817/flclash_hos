/**
 * Segmented control (single choice among 2-4 options) and wrapping choice
 * chips (single or multi select).
 *
 * Segmented control follows FlClash's prism_ui sizing: 44 high, 4 inset,
 * 15 pt labels, 36 high thumb (radius 18), capsule track (radius 22), thumb
 * solid primary with onPrimary labels.
 */
import { ThemeManager, ThemeSnapshot, ThemeType } from '../../services/ThemeManager';

/** options: display labels; values: stable keys sent back through onSelect. */
@Component
export struct SegmentedControl {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop options: string[] = [];
  @Prop values: string[] = [];
  @Prop selected: string = '';
  onSelect: (value: string) => void = () => {
  };

  private valueAt(index: number): string {
    return index < this.values.length ? this.values[index] : this.options[index];
  }

  build() {
    Row() {
      ForEach(this.options, (label: string, index: number) => {
        Row() {
          Text(label)
            .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
            .fontWeight(this.valueAt(index) === this.selected ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.valueAt(index) === this.selected ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(ThemeType.LINE_SUBHEADLINE))
            .textAlign(TextAlign.Center)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .height(36)
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .borderRadius(18)
        .backgroundColor(this.valueAt(index) === this.selected ? this.theme.colors.primary : '#00000000')
        .onClick(() => {
          this.onSelect(this.valueAt(index));
        })
      }, (label: string, index: number) => {
        return this.valueAt(index) + ':' + index;
      })
    }
    .width('100%')
    .height(44)
    .padding(4)
    .borderRadius(22)
    .backgroundColor(this.theme.colors.surfaceContainer)
  }
}

@Component
export struct ChoiceChips {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop options: string[] = [];
  @Prop values: string[] = [];
  /** Selected value (single) or comma-joined selected values (multi). */
  @Prop selected: string = '';
  @Prop multi: boolean = false;
  @Prop wrap: boolean = true;
  onSelect: (value: string) => void = () => {
  };
  onMultiChange: (values: string[]) => void = () => {
  };

  private valueAt(index: number): string {
    return index < this.values.length ? this.values[index] : this.options[index];
  }

  private isSelected(index: number): boolean {
    const v: string = this.valueAt(index);
    if (this.multi) {
      const parts: string[] = this.selected.split(',');
      return parts.indexOf(v) >= 0;
    }
    return v === this.selected;
  }

  private toggle(index: number): void {
    const v: string = this.valueAt(index);
    if (!this.multi) {
      this.onSelect(v);
      return;
    }
    const parts: string[] = this.selected === '' ? [] : this.selected.split(',');
    const at: number = parts.indexOf(v);
    if (at >= 0) {
      parts.splice(at, 1);
    } else {
      parts.push(v);
    }
    this.onMultiChange(parts);
  }

  build() {
    Flex({ wrap: this.wrap ? FlexWrap.Wrap : FlexWrap.NoWrap }) {
      ForEach(this.options, (label: string, index: number) => {
        Text(label)
          .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
          .fontWeight(this.isSelected(index) ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.isSelected(index) ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_SUBHEADLINE))
          .maxLines(1)
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .margin({ right: 8, bottom: 8 })
          .borderRadius(16)
          .backgroundColor(this.isSelected(index) ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.toggle(index);
          })
      }, (label: string, index: number) => {
        return this.valueAt(index) + ':' + index;
      })
    }
    .width('100%')
  }
}
