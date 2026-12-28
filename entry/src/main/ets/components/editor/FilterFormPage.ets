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
import { SectionHeader } from '../common/SectionHeader';
import { EmptyState } from '../common/EmptyState';
import { Glyph } from '../common/Glyph';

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

  @Builder
  errorBanner() {
    Row({ space: 8 }) {
      Text('!')
        .fontSize(this.theme.scaled(14))
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme.colors.error)
      Text(this.errorMsg)
        .fontSize(this.theme.scaled(14))
        .fontColor(this.theme.colors.error)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
    }
    .width('100%')
    .padding(12)
    .borderRadius(16)
    .backgroundColor(this.theme.colors.surfaceContainerHigh)
    .margin({ top: 4, bottom: 4 })
  }

  /** FormRow + FormRowTextField: label on the left, bare right-aligned input. */
  @Builder
  inputRow(label: string, value: string, placeholder: string, onChange: (v: string) => void) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(this.theme.scaled(16))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
      TextInput({ text: value, placeholder: placeholder })
        .layoutWeight(1)
        .height(44)
        .fontSize(this.theme.scaled(15))
        .fontColor(this.theme.colors.onSurface)
        .placeholderColor(this.theme.colors.outline)
        .backgroundColor('#00000000')
        .padding(0)
        .textAlign(TextAlign.End)
        .caretColor(this.theme.colors.primary)
        .onChange((v: string) => {
          onChange(v);
        })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  pageHeader(title: string, actionLabel: string, onAction: () => void) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(this.theme.scaled(20))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (actionLabel !== '') {
        Text(actionLabel)
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .borderRadius(12)
          .backgroundColor(this.theme.colors.surfaceContainerHigh)
          .onClick(() => {
            onAction();
          })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 8, bottom: 4 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Column() {
      if (!this.loaded) {
        Column() {
          Glyph({ icon: $r('app.media.ic_settings'), iconSize: 40, tint: this.theme.colors.outline })
          Text(Strings.t(K.editorUnavailable))
            .fontSize(this.theme.scaled(15))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .textAlign(TextAlign.Center)
            .margin({ top: 12 })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
      } else if (this.editing) {
        Column() {
          this.pageHeader(this.editIndex >= 0 ? Strings.t(K.edit) + ' · ' + Strings.t(K.filter) :
            Strings.t(K.addFilters), '', () => {
          })

          Scroll() {
            Column() {
              Card({ inset: 14 }) {
                Column() {
                  this.inputRow(Strings.t(K.label), this.fLabel, Strings.t(K.required), (v: string) => {
                    this.fLabel = v;
                  })
                  Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
                  Column({ space: 6 }) {
                    Text(Strings.t(K.regex))
                      .fontSize(this.theme.scaled(16))
                      .fontColor(this.theme.colors.onSurface)
                      .fontFamily(this.theme.fontFamily)
                      .width('100%')
                    TextArea({ text: this.fRegex, placeholder: 'regexp (use ` to combine parts)' })
                      .height(88)
                      .fontSize(this.theme.scaled(14))
                      .fontFamily('monospace')
                      .fontColor(this.theme.colors.onSurface)
                      .placeholderColor(this.theme.colors.outline)
                      .backgroundColor(this.theme.colors.surfaceContainer)
                      .borderRadius(12)
                      .padding(10)
                      .caretColor(this.theme.colors.primary)
                      .onChange((value: string) => {
                        this.fRegex = value;
                        this.testing = false;
                      })
                    if (this.fRegex.trim() !== '') {
                      Text('Parts: ' + filterParts(this.fRegex.trim()).join(' | '))
                        .fontSize(this.theme.scaled(12))
                        .fontFamily('monospace')
                        .fontColor(this.theme.colors.onSurfaceVariant)
                        .maxLines(2)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .width('100%')
                    }
                  }
                  .width('100%')
                  .padding({ top: 10, bottom: 2 })
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')
              }

              SectionHeader({ title: 'Test' })
              Card({ inset: 14 }) {
                Column({ space: 10 }) {
                  Row({ space: 8 }) {
                    TextInput({ text: this.sample, placeholder: 'sample text' })
                      .height(42)
                      .layoutWeight(1)
                      .fontSize(this.theme.scaled(15))
                      .fontColor(this.theme.colors.onSurface)
                      .placeholderColor(this.theme.colors.outline)
                      .backgroundColor(this.theme.colors.surfaceContainer)
                      .borderRadius(12)
                      .padding({ left: 12, right: 12 })
                      .caretColor(this.theme.colors.primary)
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
                      .fontSize(this.theme.scaled(13))
                      .fontFamily('monospace')
                      .fontColor(this.testResult().indexOf('MATCH') === 0 ? this.theme.colors.success :
                      this.theme.colors.onSurfaceVariant)
                      .width('100%')
                  }
                }
                .width('100%')
              }

              if (this.notice !== '') {
                Text(this.notice)
                  .fontSize(this.theme.scaled(13))
                  .fontColor(this.theme.colors.warning)
                  .fontFamily(this.theme.fontFamily)
                  .width('100%')
                  .padding({ left: 4, right: 4, top: 10 })
              }

              if (this.errorMsg !== '') {
                this.errorBanner()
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
              .margin({ top: 16 })
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: 24 })
          }
          .layoutWeight(1)
          .width('100%')
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
        }
        .width('100%')
        .layoutWeight(1)
      } else {
        this.pageHeader(this.title !== '' ? this.title : Strings.t(K.filters), Strings.t(K.add), () => {
          this.startAdd();
        })

        Scroll() {
          Column() {
            if (this.filters.length === 0) {
              EmptyState({
                icon: $r('app.media.ic_settings'),
                title: Strings.t(K.nullTip, [Strings.t(K.filters)])
              })
            } else {
              Card({ inset: 0 }) {
                Column() {
                  ForEach(this.filters, (item: FilterDef, index: number) => {
                    Column() {
                      Row({ space: 8 }) {
                        Column({ space: 2 }) {
                          Text(item.label)
                            .fontSize(this.theme.scaled(16))
                            .fontColor(this.theme.colors.onSurface)
                            .fontFamily(this.theme.fontFamily)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .width('100%')
                          Text(item.regex)
                            .fontSize(this.theme.scaled(13))
                            .fontFamily('monospace')
                            .fontColor(this.theme.colors.primary)
                            .maxLines(1)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                            .width('100%')
                        }
                        .alignItems(HorizontalAlign.Start)
                        .layoutWeight(1)
                        .onClick(() => {
                          this.startEdit(index);
                        })

                        Row() {
                          Glyph({
                            icon: $r('app.media.ic_edit'),
                            iconSize: 18,
                            tint: this.theme.colors.primary
                          })
                        }
                        .width(32)
                        .height(32)
                        .justifyContent(FlexAlign.Center)
                        .borderRadius(16)
                        .onClick(() => {
                          this.startEdit(index);
                        })

                        Row() {
                          Glyph({
                            icon: $r('app.media.ic_delete'),
                            iconSize: 18,
                            tint: this.theme.colors.error
                          })
                        }
                        .width(32)
                        .height(32)
                        .justifyContent(FlexAlign.Center)
                        .borderRadius(16)
                        .onClick(() => {
                          this.deleteFilter(index);
                        })
                      }
                      .width('100%')
                      .padding({ left: 16, right: 8, top: 12, bottom: 12 })
                      .alignItems(VerticalAlign.Center)

                      if (index < this.filters.length - 1) {
                        Divider()
                          .color(this.theme.colors.outlineVariant)
                          .strokeWidth(0.5)
                      }
                    }
                  }, (item: FilterDef, index: number) => index.toString() + ':' + item.label + ':' + item.regex)
                }
                .width('100%')
              }
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 24 })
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
