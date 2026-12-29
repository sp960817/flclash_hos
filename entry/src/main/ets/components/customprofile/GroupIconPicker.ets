import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { K, Strings } from '../../services/Strings';
import { lookupIconInSets } from '../../services/IconResolver';
import { IconSet, IconSetIcon } from '../../services/models/ProfileModels';
import { ProfilesState } from '../../services/state/ProfilesState';
import { GroupIcon } from '../proxies/GroupIcon';
import { ActionButton } from '../common/ActionButton';
import { Card } from '../common/Card';
import { SearchField } from '../common/SearchField';
import { PROFILE_CARD_RADIUS, PROFILE_INPUT_RADIUS } from '../profiles/ProfileTheme';

const PAGE_SIZE: number = 24;

@Component
export struct GroupIconPicker {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop groupName: string = '';
  @Prop current: string = '';
  onClose: () => void = () => {};
  onPick: (value: string) => void = () => {};
  @State value: string = '';
  @State query: string = '';
  @State page: number = 0;
  @State choices: IconSetIcon[] = [];
  private sets: IconSet[] = [];
  private suggested: string = '';

  aboutToAppear(): void {
    this.value = this.current;
    this.sets = ProfilesState.ensure().iconSets;
    this.suggested = lookupIconInSets(this.sets, this.groupName, '', 1);
    this.filterIcons('');
  }

  private filterIcons(input: string): void {
    this.query = input;
    const term: string = input.trim().toLowerCase();
    const result: IconSetIcon[] = [];
    const seen: Set<string> = new Set<string>();
    for (const set of this.sets) {
      for (const icon of set.icons) {
        const label: string = set.name + ' · ' + icon.name;
        if (seen.has(icon.url) || !label.toLowerCase().includes(term)) {
          continue;
        }
        seen.add(icon.url);
        const choice: IconSetIcon = new IconSetIcon();
        choice.name = label;
        choice.url = icon.url;
        if (choice.url === this.suggested) {
          result.unshift(choice);
        } else {
          result.push(choice);
        }
      }
    }
    this.page = 0;
    this.choices = result;
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 4 }) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.chevron_backward')).fontSize(24).fontColor([this.theme.colors.onSurface])
        }
        .width(44)
        .height(44)
        .padding(0)
        .backgroundColor(Color.Transparent)
        .accessibilityText(Strings.t(K.close))
        .onClick(() => this.onClose())
        Text(Strings.t(K.icon))
          .fontSize(this.theme.scaled(20))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.value !== '') {
          Button(Strings.t(K.remove))
            .backgroundColor(Color.Transparent)
            .fontSize(this.theme.scaled(14))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 8, right: 8, top: 8, bottom: 8 })
            .onClick(() => this.onPick(''))
        }
      }
      .width('100%')
      .padding({ left: 8, right: 12, top: 6, bottom: 6 })
      .alignItems(VerticalAlign.Center)

      Card({ inset: 12, cornerRadius: PROFILE_CARD_RADIUS }) {
        Row({ space: 12 }) {
          GroupIcon({ src: this.value, groupName: this.groupName, boxSize: 44 })
          TextInput({ text: this.value, placeholder: Strings.t(K.iconUrl) })
            .layoutWeight(1)
            .height(44)
            .fontSize(this.theme.scaled(14))
            .fontColor(this.theme.colors.onSurface)
            .placeholderColor(this.theme.colors.outline)
            .fontFamily(this.theme.fontFamily)
            .backgroundColor(this.theme.colors.surfaceContainer)
            .borderRadius(PROFILE_INPUT_RADIUS)
            .padding({ left: 12, right: 12 })
            .onChange((v: string) => {
              this.value = v.trim();
            })
          ActionButton({ label: Strings.t(K.confirm), variant: 'filled', onTap: () => this.onPick(this.value) })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }

      if (this.sets.length === 0) {
        Text(Strings.t(K.iconSetsEmptyTip))
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ top: 28, bottom: 28 })
          .textAlign(TextAlign.Center)
          .borderRadius(PROFILE_CARD_RADIUS)
          .backgroundColor(this.theme.colors.surfaceContainer)
      } else {
        Row({ space: 10 }) {
          Row() {
            SearchField({
              text: this.query,
              placeholder: Strings.t(K.search),
              onTextChange: (v: string) => {
                this.filterIcons(v);
              }
            })
          }
          .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.choices.length === 0) {
          Text(Strings.t(K.noData))
            .fontSize(this.theme.scaled(14))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ top: 24, bottom: 24 })
            .textAlign(TextAlign.Center)
        }
        Grid() {
          ForEach(this.choices.slice(this.page * PAGE_SIZE, (this.page + 1) * PAGE_SIZE), (icon: IconSetIcon) => {
            GridItem() {
              Column({ space: 6 }) {
                GroupIcon({ src: icon.url, groupName: icon.name, boxSize: 44 })
                Text(icon.name)
                  .fontSize(this.theme.scaled(11))
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(2)
                  .textAlign(TextAlign.Center)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .width('100%')
              .padding({ left: 6, right: 6, top: 10, bottom: 10 })
              .borderRadius(16)
              .backgroundColor(this.value === icon.url ? this.theme.colors.primaryContainer : this.theme.colors.surface)
              .border({ width: this.value === icon.url ? 1.5 : 0, color: this.theme.colors.primary })
              .onClick(() => this.onPick(icon.url))
            }
            .height(104)
          }, (icon: IconSetIcon) => icon.url + '|' + icon.name + '|' + (this.value === icon.url ? '1' : '0'))
        }
        .columnsTemplate('1fr 1fr 1fr')
        .columnsGap(8)
        .rowsGap(8)
        .layoutWeight(1)
        .width('100%')

        if (this.choices.length > PAGE_SIZE) {
          Row({ space: 16 }) {
            ActionButton({
              label: '‹',
              variant: 'tonal',
              isEnabled: this.page > 0,
              onTap: () => {
                this.page--;
              }
            })
            Text((this.page + 1).toString() + ' / ' + Math.ceil(this.choices.length / PAGE_SIZE).toString())
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
            ActionButton({
              label: '›',
              variant: 'tonal',
              isEnabled: (this.page + 1) * PAGE_SIZE < this.choices.length,
              onTap: () => {
                this.page++;
              }
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
        }
      }
    }
    .padding({ left: 16, right: 16, top: 8, bottom: 16 })
    .width('100%')
    .height('100%')
  }
}
