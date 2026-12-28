import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { K, Strings } from '../../services/Strings';
import { lookupIconInSets } from '../../services/IconResolver';
import { IconSet, IconSetIcon } from '../../services/models/ProfileModels';
import { ProfilesState } from '../../services/state/ProfilesState';
import { GroupIcon } from '../proxies/GroupIcon';
import { ActionButton } from '../common/ActionButton';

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
      Row({ space: 12 }) {
        Text('‹').fontSize(24).fontColor(this.theme.colors.primary)
          .padding(8).onClick(() => this.onClose())
        Text(Strings.t(K.icon)).fontSize(this.theme.scaled(18))
          .fontColor(this.theme.colors.onSurface).layoutWeight(1)
        if (this.value !== '') {
          Text(Strings.t(K.remove)).fontColor(this.theme.colors.primary)
            .onClick(() => this.onPick(''))
        }
      }.width('100%')
      Row({ space: 10 }) {
        GroupIcon({ src: this.value, groupName: this.groupName, boxSize: 44 })
        TextInput({ text: this.value, placeholder: Strings.t(K.iconUrl) })
          .layoutWeight(1).onChange((v: string) => {
            this.value = v.trim();
          })
        ActionButton({ label: Strings.t(K.confirm), variant: 'filled', onTap: () => this.onPick(this.value) })
      }.width('100%')
      if (this.sets.length === 0) {
        Text(Strings.t(K.iconSetsEmptyTip)).fontColor(this.theme.colors.onSurfaceVariant)
      } else {
        TextInput({ text: this.query, placeholder: Strings.t(K.search) })
          .onChange((v: string) => this.filterIcons(v))
        if (this.choices.length === 0) {
          Text(Strings.t(K.noData)).fontColor(this.theme.colors.onSurfaceVariant)
        }
        Grid() {
          ForEach(this.choices.slice(this.page * PAGE_SIZE, (this.page + 1) * PAGE_SIZE), (icon: IconSetIcon) => {
            GridItem() {
              Column({ space: 6 }) {
                GroupIcon({ src: icon.url, groupName: icon.name, boxSize: 44 })
                Text(icon.name).fontSize(this.theme.scaled(12)).maxLines(2)
                  .textAlign(TextAlign.Center).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontColor(this.theme.colors.onSurface)
              }.width('100%').padding(6).borderRadius(12)
                .backgroundColor(this.value === icon.url ? this.theme.colors.surfaceContainer : Color.Transparent)
                .onClick(() => this.onPick(icon.url))
            }.height(100)
          }, (icon: IconSetIcon) => icon.url + '|' + icon.name)
        }.columnsTemplate('1fr 1fr 1fr').columnsGap(8).rowsGap(8).layoutWeight(1)
        if (this.choices.length > PAGE_SIZE) {
          Row({ space: 20 }) {
            Button('‹').enabled(this.page > 0).onClick(() => {
              this.page--;
            })
            Text((this.page + 1).toString() + ' / ' + Math.ceil(this.choices.length / PAGE_SIZE).toString())
              .fontColor(this.theme.colors.onSurface)
            Button('›').enabled((this.page + 1) * PAGE_SIZE < this.choices.length).onClick(() => {
              this.page++;
            })
          }
        }
      }
    }.padding(16).width('100%').height('100%')
  }
}
