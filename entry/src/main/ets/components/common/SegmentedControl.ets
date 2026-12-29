/**
 * Segmented control (single choice among 2-4 options) and wrapping choice
 * chips (single or multi select). The single-choice control uses the official
 * CapsuleSegmentButtonV2 component and maps its system styling to the app
 * palette. Native capsule buttons wrap independently for longer option lists.
 */
import {
  CapsuleSegmentButtonV2,
  ColorMetrics,
  LengthMetrics,
  SegmentButtonV2ItemOptions,
  SegmentButtonV2Items
} from '@kit.ArkUI';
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

  private selectedIndex(): number {
    for (let i = 0; i < this.options.length; i++) {
      if (this.valueAt(i) === this.selected) {
        return i;
      }
    }
    return 0;
  }

  private items(): SegmentButtonV2Items {
    const list: SegmentButtonV2ItemOptions[] = [];
    for (let i = 0; i < this.options.length; i++) {
      const item: SegmentButtonV2ItemOptions = {
        text: this.options[i]
      };
      list.push(item);
    }
    return new SegmentButtonV2Items(list);
  }

  build() {
    CapsuleSegmentButtonV2({
      items: this.items(),
      selectedIndex: this.selectedIndex(),
      $selectedIndex: (index: number) => {
        if (index >= 0 && index < this.options.length) {
          this.onSelect(this.valueAt(index));
        }
      },
      itemSpace: LengthMetrics.vp(4),
      itemMinHeight: LengthMetrics.vp(36),
      buttonMinHeight: LengthMetrics.vp(44),
      buttonBorderRadius: LengthMetrics.vp(22),
      itemBorderRadius: LengthMetrics.vp(18),
      buttonPadding: LengthMetrics.vp(4),
      buttonBackgroundColor: ColorMetrics.resourceColor(this.theme.colors.surfaceContainer),
      itemSelectedBackgroundColor: ColorMetrics.resourceColor(this.theme.colors.primary),
      itemFontColor: ColorMetrics.resourceColor(this.theme.colors.onSurface),
      itemSelectedFontColor: ColorMetrics.resourceColor(this.theme.colors.onPrimary),
      itemFontSize: LengthMetrics.fp(this.theme.scaled(ThemeType.SUBHEADLINE)),
      itemSelectedFontSize: LengthMetrics.fp(this.theme.scaled(ThemeType.SUBHEADLINE)),
      itemFontWeight: FontWeight.Normal,
      itemSelectedFontWeight: FontWeight.Medium,
      enableStateAnimation: true
    })
      .width('100%')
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
        Button({ type: ButtonType.Capsule, stateEffect: true }) {
          Text(label)
            .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
            .fontWeight(this.isSelected(index) ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.isSelected(index) ? this.theme.colors.onPrimary : this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(ThemeType.LINE_SUBHEADLINE))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .constraintSize({ minWidth: 44, minHeight: 36, maxWidth: 'calc(100% - 8vp)' })
        .padding({ left: 14, right: 14, top: 7, bottom: 7 })
        .margin({ right: 8, bottom: 8 })
        .backgroundColor(this.isSelected(index) ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
        .accessibilityText(label)
        .accessibilitySelected(this.isSelected(index))
        .onClick(() => {
          this.toggle(index);
        })
      }, (label: string, index: number) => {
        return this.valueAt(index) + ':' + index + ':' + label;
      })
    }
    .width('100%')
  }
}
