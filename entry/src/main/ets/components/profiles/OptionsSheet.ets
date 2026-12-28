/**
 * Generic option list bottom sheet (FlClash PopupMenu / ListItem.options):
 * leading glyph per action, destructive entries in the error color.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { BottomSheet } from '../common/Sheet';
import { ListRow } from '../common/ListRow';

export class OptionItem {
  key: string = '';
  label: string = '';
  destructive: boolean = false;
  icon: Resource | null = null;

  constructor(key: string, label: string, destructive: boolean = false, icon: Resource | null = null) {
    this.key = key;
    this.label = label;
    this.destructive = destructive;
    this.icon = icon;
  }
}

@Component
export struct OptionsSheet {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Link visible: boolean;
  @Prop title: string = '';
  @Prop items: OptionItem[] = [];
  onPick: (key: string) => void = () => {
  };

  private pick(key: string): void {
    this.getUIContext().animateTo({ duration: 140, curve: Curve.EaseIn }, () => {
      this.visible = false;
    });
    this.onPick(key);
  }

  build() {
    BottomSheet({ visible: $visible, title: this.title, maxHeightRatio: 0.66 }) {
      Column() {
        ForEach(this.items, (item: OptionItem, index: number) => {
          Column() {
            if (index > 0) {
              Divider()
                .color(this.theme.colors.outlineVariant)
                .strokeWidth(0.5)
                .opacity(0.6)
            }
            ListRow({
              title: item.label,
              destructive: item.destructive,
              showChevron: false,
              icon: item.icon,
              onTap: () => {
                this.pick(item.key);
              }
            })
          }
          .width('100%')
        }, (item: OptionItem) => item.key)
      }
      .width('100%')
    }
  }
}
