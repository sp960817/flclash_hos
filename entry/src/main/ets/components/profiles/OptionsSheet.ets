/**
 * Generic option list bottom sheet (FlClash PopupMenu / ListItem.options).
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { BottomSheet } from '../common/Sheet';
import { ListRow } from '../common/ListRow';

export class OptionItem {
  key: string = '';
  label: string = '';
  destructive: boolean = false;

  constructor(key: string, label: string, destructive: boolean = false) {
    this.key = key;
    this.label = label;
    this.destructive = destructive;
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
    BottomSheet({ visible: $visible, title: this.title, maxHeightRatio: 0.62 }) {
      Column() {
        ForEach(this.items, (item: OptionItem) => {
          ListRow({
            title: item.label,
            destructive: item.destructive,
            showChevron: false,
            onTap: () => {
              this.pick(item.key);
            }
          })
        }, (item: OptionItem) => item.key)
      }
      .width('100%')
      .padding({ top: 4 })
    }
  }
}
