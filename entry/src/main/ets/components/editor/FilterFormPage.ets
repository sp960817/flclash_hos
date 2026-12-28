/**
 * Filters form — port of FlClash v0.9.7 `views/config/filters.dart` and
 * `features/form/filter.dart` (T5, backed by `validate.filters`).
 *
 * FlClash's Filter model is `{label, regex}`; mihomo splits the regex on
 * backticks into parts and matches each part as its own regex. This page
 * manages that list (add / edit / delete / save) and checks a regex through
 * `validate.filters` before saving — when the core is not connected the check
 * is skipped, like FlClash's `checkFilters` returning null.
 *
 * The list is handed in and returned through FilterFormSession; persistence
 * lives in the caller (WS2 settings / app prefs).
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { K, Strings } from '../../services/Strings';
import {
  FilterDef,
  FilterFormRequest,
  filterParts,
  filterMatchesSample
} from '../../services/models/EditorModels';
import { FilterFormSession } from '../../services/state/EditorState';
import { EditorApi } from '../../services/EditorApi';
import { ShellBack } from '../Shell';
import { ActionButton } from '../common/ActionButton';
import { Card } from '../common/Card';

@Component
export struct FilterFormPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;

  @State loaded: boolean = false;
  @State title: string = '';
  @State filters: FilterDef[] = [];
  @State editing: boolean = false;
  @State editIndex: number = -1;
  @State fLabel: string = '';
  @State fRegex: string = '';
  @State errorMsg: string = '';
  @State notice: string = '';
  @State sample: string = '';
  @State testing: boolean = false;

  private onSaveCb: ((filters: FilterDef[]) => void) | null = null;

  aboutToAppear(): void {
    const req: FilterFormRequest | null = FilterFormSession.take();
    if (req === null) {
      this.loaded = false;
      return;
    }
    this.loaded = true;
    this.title = req.title;
    const list: FilterDef[] = [];
    for (let i = 0; i < req.filters.length; i++) {
      list.push(req.filters[i].clone());
    }
    this.filters = list;
    this.onSaveCb = req.onSave;
  }

  private labelTaken(label: string, index: number): boolean {
    for (let i = 0; i < this.filters.length; i++) {
      if (i !== index && this.filters[i].label === label) {
        return true;
      }
    }
    return false;
  }

  private localError(): string {
    const label: string = this.fLabel.trim();
    const regex: string = this.fRegex.trim();
    if (label === '') {
      return Strings.t(K.emptyTip, ['Label']);
    }
    if (this.labelTaken(label, this.editIndex)) {
      return Strings.t(K.existsTip, ['Label']);
    }
    if (regex === '') {
      return Strings.t(K.emptyTip, [Strings.t(K.regex)]);
    }
    if (filterParts(regex).length === 0) {
      return Strings.t(K.emptyTip, [Strings.t(K.regex)]);
    }
    return '';
  }

  private async submitFilter(): Promise<void> {
    const local: string = this.localError();
    if (local !== '') {
      this.errorMsg = local;
      return;
    }
    const label: string = this.fLabel.trim();
    const regex: string = this.fRegex.trim();
    let regexError: string = '';
    try {
      const issues: Map<number, string> = await EditorApi.validateFilters([regex]);
      const msg: string | undefined = issues.get(0);
      if (msg !== undefined) {
        regexError = Strings.t(K.customIssueInvalidFilter, [label, msg]);
      }
    } catch (err) {
      this.notice = 'Core not connected — regex was not validated';
    }
    if (regexError !== '') {
      this.errorMsg = regexError;
      return;
    }
    const next: FilterDef[] = this.filters.slice();
    const def: FilterDef = new FilterDef(label, regex);
    if (this.editIndex >= 0 && this.editIndex < next.length) {
      next[this.editIndex] = def;
    } else {
      next.push(def);
    }
    this.filters = next;
    this.editing = false;
    this.editIndex = -1;
    this.fLabel = '';
    this.fRegex = '';
    this.errorMsg = '';
  }

  private startAdd(): void {
    this.editIndex = -1;
    this.fLabel = '';
    this.fRegex = '';
    this.errorMsg = '';
    this.editing = true;
  }

  private startEdit(index: number): void {
    this.editIndex = index;
    this.fLabel = this.filters[index].label;
    this.fRegex = this.filters[index].regex;
    this.errorMsg = '';
    this.editing = true;
  }

  private deleteFilter(index: number): void {
    const next: FilterDef[] = this.filters.slice();
    next.splice(index, 1);
    this.filters = next;
  }

  private saveAll(): void {
    if (this.onSaveCb !== null) {
      const out: FilterDef[] = [];
      for (let i = 0; i < this.filters.length; i++) {
        out.push(this.filters[i].clone());
      }
      this.onSaveCb(out);
    }
    FilterFormSession.close();
    ShellBack.dispatch();
  }

  private cancel(): void {
    FilterFormSession.close();
    ShellBack.dispatch();
  }

  private testResult(): string {
    if (!this.testing) {
      return '';
    }
    const sample: string = this.sample;
    const regex: string = this.fRegex;
    if (sample === '' || regex === '') {
      return '';
    }
    const parts: string[] = filterParts(regex);
    let matched: boolean = false;
    try {
      matched = filterMatchesSample(regex, sample);
    } catch (err) {
      matched = false;
    }
    return (matched ? 'MATCH' : 'no match') + '  (' + parts.length.toString() + ' part' +
      (parts.length === 1 ? '' : 's') + ')';
  }

  build() {
    Column() {
      if (!this.loaded) {
        Column() {
          Text(Strings.t(K.editorUnavailable))
            .fontSize(this.theme.scaled(14))
            .fontColor(this.theme.colors.onSurfaceVariant)
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else if (this.editing) {
        Scroll() {
          Column({ space: 10 }) {
            Text(this.editIndex >= 0 ? Strings.t(K.edit) + ' · ' + Strings.t(K.filter) :
              Strings.t(K.addFilters))
              .fontSize(this.theme.scaled(17))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .width('100%')

            Card({ inset: 14 }) {
              Column({ space: 8 }) {
                Text('Label')
                  .fontSize(this.theme.scaled(12))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .width('100%')
                TextInput({ text: this.fLabel, placeholder: 'Label' })
                  .height(42)
                  .fontSize(this.theme.scaled(14))
                  .fontColor(this.theme.colors.onSurface)
                  .placeholderColor(this.theme.colors.outline)
                  .backgroundColor(this.theme.colors.surfaceContainer)
                  .borderRadius(12)
                  .onChange((value: string) => {
                    this.fLabel = value;
                  })
                Text(Strings.t(K.regex))
                  .fontSize(this.theme.scaled(12))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .width('100%')
                TextArea({ text: this.fRegex, placeholder: 'regexp (use ` to combine parts)' })
                  .height(96)
                  .fontSize(this.theme.scaled(13))
                  .fontFamily('monospace')
                  .fontColor(this.theme.colors.onSurface)
                  .placeholderColor(this.theme.colors.outline)
                  .backgroundColor(this.theme.colors.surfaceContainer)
                  .borderRadius(12)
                  .onChange((value: string) => {
                    this.fRegex = value;
                    this.testing = false;
                  })
                if (this.fRegex.trim() !== '') {
                  Text('Parts: ' + filterParts(this.fRegex.trim()).join(' | '))
                    .fontSize(this.theme.scaled(11))
                    .fontFamily('monospace')
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .width('100%')
                }
              }
              .width('100%')
            }

            Card({ inset: 14 }) {
              Column({ space: 8 }) {
                Text('Test')
                  .fontSize(this.theme.scaled(12))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.primary)
                  .width('100%')
                Row({ space: 8 }) {
                  TextInput({ text: this.sample, placeholder: 'sample text' })
                    .height(40)
                    .layoutWeight(1)
                    .fontSize(this.theme.scaled(13))
                    .fontColor(this.theme.colors.onSurface)
                    .placeholderColor(this.theme.colors.outline)
                    .backgroundColor(this.theme.colors.surfaceContainer)
                    .borderRadius(12)
                    .onChange((value: string) => {
                      this.sample = value;
                      this.testing = false;
                    })
                  ActionButton({
                    label: 'Test',
                    variant: 'tonal',
                    onTap: () => {
                      this.testing = true;
                    }
                  })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
                if (this.testResult() !== '') {
                  Text(this.testResult())
                    .fontSize(this.theme.scaled(12))
                    .fontFamily('monospace')
                    .fontColor(this.theme.colors.onSurface)
                    .width('100%')
                }
              }
              .width('100%')
            }

            if (this.errorMsg !== '') {
              Text(this.errorMsg)
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.error)
                .width('100%')
            }
            if (this.notice !== '') {
              Text(this.notice)
                .fontSize(this.theme.scaled(11))
                .fontColor(this.theme.colors.warning)
                .width('100%')
            }

            // ActionButton `stretch` is width('100%'); inside a multi-button Row it pushes
            // every sibling off-screen, so stretch is dropped and each button is centered
            // in its own weighted cell (same fix as DisclaimerPage consent bar).
            Row({ space: 10 }) {
              Row() {
                ActionButton({
                  label: Strings.t(K.cancel),
                  variant: 'tonal',
                  onTap: () => {
                    this.editing = false;
                    this.errorMsg = '';
                  }
                })
              }
              .layoutWeight(1)
              .justifyContent(FlexAlign.Center)
              Row() {
                ActionButton({
                  label: Strings.t(K.save),
                  variant: 'filled',
                  onTap: () => {
                    this.submitFilter();
                  }
                })
              }
              .layoutWeight(1)
              .justifyContent(FlexAlign.Center)
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: 24 })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      } else {
        Scroll() {
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Text(this.title !== '' ? this.title : Strings.t(K.filters))
                .fontSize(this.theme.scaled(18))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .layoutWeight(1)
              Text(Strings.t(K.add))
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.primary)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(10)
                .backgroundColor(this.theme.colors.surfaceContainerHigh)
                .onClick(() => {
                  this.startAdd();
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            if (this.filters.length === 0) {
              Text(Strings.t(K.nullTip, [Strings.t(K.filters)]))
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .width('100%')
                .padding({ top: 24, bottom: 24 })
                .textAlign(TextAlign.Center)
            }

            ForEach(this.filters, (item: FilterDef, index: number) => {
              Card({ inset: 12 }) {
                Row({ space: 8 }) {
                  Column({ space: 3 }) {
                    Text(item.label)
                      .fontSize(this.theme.scaled(15))
                      .fontColor(this.theme.colors.onSurface)
                      .width('100%')
                    Text(item.regex)
                      .fontSize(this.theme.scaled(12))
                      .fontFamily('monospace')
                      .fontColor(this.theme.colors.onSurfaceVariant)
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .width('100%')
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  .onClick(() => {
                    this.startEdit(index);
                  })
                  Text(Strings.t(K.edit))
                    .fontSize(this.theme.scaled(12))
                    .fontColor(this.theme.colors.primary)
                    .padding(6)
                    .onClick(() => {
                      this.startEdit(index);
                    })
                  Text(Strings.t(K.delete))
                    .fontSize(this.theme.scaled(12))
                    .fontColor(this.theme.colors.error)
                    .padding(6)
                    .onClick(() => {
                      this.deleteFilter(index);
                    })
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)
              }
            }, (item: FilterDef, index: number) => index.toString() + ':' + item.label + ':' + item.regex)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: 24 })
        }
        .layoutWeight(1)
        .width('100%')
        .align(Alignment.Top)
        .scrollBar(BarState.Off)

        Row({ space: 10 }) {
          Row() {
            ActionButton({
              label: Strings.t(K.cancel),
              variant: 'tonal',
              onTap: () => {
                this.cancel();
              }
            })
          }
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          Row() {
            ActionButton({
              label: Strings.t(K.save),
              variant: 'filled',
              onTap: () => {
                this.saveAll();
              }
            })
          }
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 14 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
