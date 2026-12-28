/**
 * Segmented control (single choice among 2-4 options) and wrapping choice
 * chips (single or multi select).
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';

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

  private selectedIndex(): number {
    for (let i = 0; i < this.options.length; i++) {
      if (this.valueAt(i) === this.selected) {
        return i;
      }
    }
    return 0;
  }

  build() {
    Row() {
      ForEach(this.options, (label: string, index: number) => {
        Text(label)
          .fontSize(this.theme.scaled(14))
          .fontWeight(this.valueAt(index) === this.selected ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.valueAt(index) === this.selected ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .textAlign(TextAlign.Center)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
          .padding({ top: 9, bottom: 9, left: 6, right: 6 })
          .borderRadius(14)
          .backgroundColor(this.valueAt(index) === this.selected ? this.theme.colors.primary : '#00000000')
          .onClick(() => {
            this.onSelect(this.valueAt(index));
          })
      }, (label: string, index: number) => {
        return this.valueAt(index) + ':' + index;
      })
    }
    .width('100%')
    .padding(4)
    .borderRadius(18)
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
          .fontSize(this.theme.scaled(13))
          .fontWeight(this.isSelected(index) ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.isSelected(index) ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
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
