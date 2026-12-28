/**
 * Generic form field renderer (WS2).
 *
 * Renders `FormField[]` with the WS1 kit (FormRow/SwitchRow/ListRow/
 * SegmentedControl/BottomSheet/ActionButton) and hosts the modal editors:
 *   - select sheet        (ordered option picker)
 *   - list sheet          (list<string> editor: edit / delete / add)
 *   - map sheet           (map<string,string> editor: key + value rows)
 *   - nested sheet        (children of a nested field: list + segmented)
 *
 * Usage:
 *   FormFields({ fields: this.fields, onFieldChange: (next) => { this.fields = replaceFormField(this.fields, next); } })
 *
 * The component never mutates the `fields` array: every change produces a
 * cloned FormField and reports it through `onFieldChange`.
 */
import { ThemeManager, ThemeSnapshot, ThemeType } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { FormField, FormOption, cloneFormField, formChoiceLabel, formListSummary, formMapSummary,
  replaceFormChild } from './FormTypes';
import { FormRow } from '../common/FormRow';
import { SwitchRow } from '../common/SwitchRow';
import { ListRow } from '../common/ListRow';
import { SegmentedControl } from '../common/SegmentedControl';
import { BottomSheet } from '../common/Sheet';
import { ActionButton } from '../common/ActionButton';
import { Glyph } from '../common/Glyph';

@Component
export struct FormFields {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop fields: FormField[] = [];
  /** Change this to force every row to be rebuilt (after loading new values). */
  @Prop keySalt: string = '';
  onFieldChange: (next: FormField) => void = () => {
  };

  // ---- modal editor state --------------------------------------------------
  @State sheetVisible: boolean = false;
  @State sheetMode: string = ''; // select | list | map | nested
  /** Working copy of the field the sheet edits (nested: the parent field). */
  @State sheetField: FormField = new FormField();
  @State draftList: string[] = [];
  @State draftKeys: string[] = [];
  @State draftValues: string[] = [];
  @State addText: string = '';
  @State addKey: string = '';
  @State addValue: string = '';
  @State editIndex: number = -1;
  /** >= 0: the list editor targets children[nestedChildIndex] of sheetField. */
  @State nestedChildIndex: number = -1;
  @State sheetError: string = '';

  // ---- keying -------------------------------------------------------------

  /**
   * ForEach key. Encodes the visible value so a changed row is re-created
   * (ArkUI ForEach reuses same-key items without re-rendering them). Text /
   * number rows keep a stable key so the TextInput keeps focus while typing.
   */
  private fieldKey(f: FormField): string {
    const base: string = f.id + '@' + this.keySalt;
    if (f.kind === 'switch') {
      return base + '|' + (f.boolValue ? '1' : '0');
    }
    if (f.kind === 'segmented' || f.kind === 'select') {
      return base + '|' + f.choice;
    }
    if (f.kind === 'list') {
      return base + '|' + f.list.join('\u0001');
    }
    if (f.kind === 'map') {
      return base + '|' + f.mapKeys.join('\u0001') + '=' + f.mapValues.join('\u0001');
    }
    if (f.kind === 'nested') {
      let sig: string = '';
      for (let i = 0; i < f.children.length; i++) {
        const c: FormField = f.children[i];
        sig += c.id + ':' + c.choice + ':' + c.list.join('\u0001') + ':' + (c.boolValue ? '1' : '0') + ';';
      }
      return base + '|' + sig;
    }
    return base;
  }

  private optionLabels(f: FormField): string[] {
    const out: string[] = [];
    for (let i = 0; i < f.options.length; i++) {
      out.push(f.options[i].label);
    }
    return out;
  }

  private optionValues(f: FormField): string[] {
    const out: string[] = [];
    for (let i = 0; i < f.options.length; i++) {
      out.push(f.options[i].value);
    }
    return out;
  }

  private digitsOnly(v: string): string {
    let out: string = '';
    for (let i = 0; i < v.length; i++) {
      const c: string = v.charAt(i);
      if (c >= '0' && c <= '9') {
        out += c;
      }
    }
    return out;
  }

  private numberHint(f: FormField): string {
    if (f.unit === '') {
      return f.hint;
    }
    return f.hint === '' ? f.unit : f.hint + ' (' + f.unit + ')';
  }

  private nestedSummary(f: FormField): string {
    const parts: string[] = [];
    for (let i = 0; i < f.children.length; i++) {
      const c: FormField = f.children[i];
      if (c.kind === 'list') {
        if (c.list.length > 0) {
          parts.push(c.list.length + '');
        }
      } else if (c.kind === 'select' || c.kind === 'segmented') {
        if (c.choice !== '' && c.choice !== 'inherit') {
          parts.push(formChoiceLabel(c));
        }
      }
    }
    return parts.join(' · ');
  }

  private emit(f: FormField): void {
    this.onFieldChange(cloneFormField(f));
  }

  // ---- sheet openers ------------------------------------------------------

  private openSelect(f: FormField): void {
    this.sheetField = cloneFormField(f);
    this.sheetMode = 'select';
    this.nestedChildIndex = -1;
    this.sheetError = '';
    this.sheetVisible = true;
  }

  private openList(f: FormField): void {
    this.sheetField = cloneFormField(f);
    this.draftList = f.list.slice();
    this.sheetMode = 'list';
    this.nestedChildIndex = -1;
    this.addText = '';
    this.editIndex = -1;
    this.sheetError = '';
    this.sheetVisible = true;
  }

  private openNestedChildList(index: number): void {
    const child: FormField = this.sheetField.children[index];
    this.draftList = child.list.slice();
    this.nestedChildIndex = index;
    this.addText = '';
    this.editIndex = -1;
    this.sheetError = '';
    this.sheetMode = 'list';
  }

  private openMap(f: FormField): void {
    this.sheetField = cloneFormField(f);
    this.draftKeys = f.mapKeys.slice();
    this.draftValues = f.mapValues.slice();
    this.sheetMode = 'map';
    this.nestedChildIndex = -1;
    this.addKey = '';
    this.addValue = '';
    this.editIndex = -1;
    this.sheetError = '';
    this.sheetVisible = true;
  }

  private openNested(f: FormField): void {
    this.sheetField = cloneFormField(f);
    this.sheetMode = 'nested';
    this.nestedChildIndex = -1;
    this.sheetError = '';
    this.sheetVisible = true;
  }

  private closeSheet(): void {
    this.sheetVisible = false;
    this.sheetMode = '';
    this.nestedChildIndex = -1;
    this.sheetError = '';
  }

  // ---- list editor actions ------------------------------------------------

  private listTargetNumeric(): boolean {
    if (this.nestedChildIndex >= 0) {
      return this.sheetField.children[this.nestedChildIndex].numeric;
    }
    return this.sheetField.numeric;
  }

  private listAdd(): void {
    let v: string = this.addText.trim();
    if (this.listTargetNumeric()) {
      v = this.digitsOnly(v);
    }
    if (v === '') {
      this.sheetError = Strings.t(K.emptyTip, ['']);
      return;
    }
    const next: string[] = this.draftList.slice();
    if (this.editIndex >= 0 && this.editIndex < next.length) {
      next[this.editIndex] = v;
      this.editIndex = -1;
    } else {
      next.push(v);
    }
    this.draftList = next;
    this.addText = '';
    this.sheetError = '';
  }

  private listDelete(index: number): void {
    const next: string[] = this.draftList.slice();
    next.splice(index, 1);
    this.draftList = next;
    this.editIndex = -1;
    this.addText = '';
  }

  private listEdit(index: number): void {
    this.editIndex = index;
    this.addText = this.draftList[index];
  }

  private listCommit(): void {
    const f: FormField = cloneFormField(this.sheetField);
    if (this.nestedChildIndex >= 0) {
      const child: FormField = cloneFormField(f.children[this.nestedChildIndex]);
      child.list = this.draftList.slice();
      f.children[this.nestedChildIndex] = child;
      this.sheetField = f;
      this.nestedChildIndex = -1;
      this.sheetMode = 'nested';
      return;
    }
    f.list = this.draftList.slice();
    this.emit(f);
    this.closeSheet();
  }

  // ---- map editor actions -------------------------------------------------

  private mapAdd(): void {
    const k: string = this.addKey.trim();
    const v: string = this.addValue.trim();
    if (k === '') {
      this.sheetError = Strings.t(K.emptyTip, ['']);
      return;
    }
    const keys: string[] = this.draftKeys.slice();
    const values: string[] = this.draftValues.slice();
    if (this.editIndex >= 0 && this.editIndex < keys.length) {
      keys[this.editIndex] = k;
      values[this.editIndex] = v;
      this.editIndex = -1;
    } else {
      const at: number = keys.indexOf(k);
      if (at >= 0) {
        values[at] = v;
      } else {
        keys.push(k);
        values.push(v);
      }
    }
    this.draftKeys = keys;
    this.draftValues = values;
    this.addKey = '';
    this.addValue = '';
    this.sheetError = '';
  }

  private mapDelete(index: number): void {
    const keys: string[] = this.draftKeys.slice();
    const values: string[] = this.draftValues.slice();
    keys.splice(index, 1);
    values.splice(index, 1);
    this.draftKeys = keys;
    this.draftValues = values;
    this.editIndex = -1;
    this.addKey = '';
    this.addValue = '';
  }

  private mapEdit(index: number): void {
    this.editIndex = index;
    this.addKey = this.draftKeys[index];
    this.addValue = this.draftValues[index];
  }

  private mapCommit(): void {
    const f: FormField = cloneFormField(this.sheetField);
    f.mapKeys = this.draftKeys.slice();
    f.mapValues = this.draftValues.slice();
    this.emit(f);
    this.closeSheet();
  }

  // ---- select / nested actions --------------------------------------------

  private selectPick(value: string): void {
    const f: FormField = cloneFormField(this.sheetField);
    f.choice = value;
    this.emit(f);
    this.closeSheet();
  }

  private nestedChildChoice(index: number, value: string): void {
    const child: FormField = cloneFormField(this.sheetField.children[index]);
    child.choice = value;
    this.sheetField = replaceFormChild(this.sheetField, child);
  }

  private nestedCommit(): void {
    this.emit(this.sheetField);
    this.closeSheet();
  }

  // ---- field rows ---------------------------------------------------------

  @Builder
  groupCaption(caption: string) {
    Text(caption)
      .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
      .fontWeight(FontWeight.Medium)
      .fontColor(this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
      .width('100%')
      .padding({ left: 4, right: 4, top: 14, bottom: 6 })
  }

  @Builder
  fieldBlock(f: FormField) {
    if (f.kind === 'switch') {
      SwitchRow({
        title: f.title,
        subtitle: f.hint,
        isOn: f.boolValue,
        interactive: f.editable,
        onToggle: (v: boolean) => {
          const c: FormField = cloneFormField(f);
          c.boolValue = v;
          this.emit(c);
        }
      })
    } else if (f.kind === 'text') {
      FormRow({
        label: f.title,
        text: f.text,
        placeholder: f.placeholder,
        hint: f.hint,
        masked: f.masked,
        editable: f.editable,
        onTextChange: (v: string) => {
          const c: FormField = cloneFormField(f);
          c.text = v;
          this.emit(c);
        }
      })
    } else if (f.kind === 'number') {
      FormRow({
        label: f.title,
        text: f.text,
        placeholder: f.placeholder,
        hint: this.numberHint(f),
        numeric: true,
        editable: f.editable,
        onTextChange: (v: string) => {
          const c: FormField = cloneFormField(f);
          c.text = this.digitsOnly(v);
          this.emit(c);
        }
      })
    } else if (f.kind === 'segmented') {
      Column({ space: 4 }) {
        Text(f.title)
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
          .width('100%')
        SegmentedControl({
          options: this.optionLabels(f),
          values: this.optionValues(f),
          selected: f.choice,
          onSelect: (v: string) => {
            const c: FormField = cloneFormField(f);
            c.choice = v;
            this.emit(c);
          }
        })
        if (f.hint !== '') {
          Text(f.hint)
            .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
            .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 4, right: 4, top: 10, bottom: 10 })
      .alignItems(HorizontalAlign.Start)
    } else if (f.kind === 'select') {
      ListRow({
        title: f.title,
        subtitle: f.hint,
        value: formChoiceLabel(f),
        onTap: () => {
          this.openSelect(f);
        }
      })
    } else if (f.kind === 'list') {
      ListRow({
        title: f.title,
        subtitle: f.hint,
        value: formListSummary(f.list),
        onTap: () => {
          this.openList(f);
        }
      })
    } else if (f.kind === 'map') {
      ListRow({
        title: f.title,
        subtitle: f.hint,
        value: formMapSummary(f.mapKeys),
        onTap: () => {
          this.openMap(f);
        }
      })
    } else if (f.kind === 'nested') {
      ListRow({
        title: f.title,
        subtitle: f.hint,
        value: this.nestedSummary(f),
        onTap: () => {
          this.openNested(f);
        }
      })
    }
  }

  @Builder
  fieldItem(f: FormField, index: number) {
    Column() {
      if (f.group !== '' && (index === 0 || this.fields[index - 1].group !== f.group)) {
        this.groupCaption(f.group)
      }
      this.fieldBlock(f)
    }
    .width('100%')
  }

  // ---- sheet bodies -------------------------------------------------------

  @Builder
  selectSheet() {
    Column() {
      ForEach(this.sheetField.options, (opt: FormOption) => {
        Row() {
          Text(opt.label)
            .fontSize(this.theme.scaled(ThemeType.BODY))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
            .layoutWeight(1)
          if (opt.value === this.sheetField.choice) {
            Glyph({ icon: $r('app.media.ic_check'), iconSize: 20, tint: this.theme.colors.primary })
          }
        }
        .width('100%')
        .padding({ left: 4, right: 4, top: 12, bottom: 12 })
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.selectPick(opt.value);
        })
      }, (opt: FormOption) => opt.value + ':' + (opt.value === this.sheetField.choice ? '1' : '0'))
    }
    .width('100%')
  }

  @Builder
  listSheet() {
    Column({ space: 8 }) {
      if (this.draftList.length === 0) {
        Text(Strings.t(K.none))
          .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ top: 8, bottom: 8 })
      }
      ForEach(this.draftList, (item: string, index: number) => {
        Row({ space: 6 }) {
          Text(item)
            .fontSize(this.theme.scaled(ThemeType.BODY))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
            .layoutWeight(1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Row() {
            Glyph({ icon: $r('app.media.ic_edit'), iconSize: 18, tint: this.theme.colors.onSurfaceVariant })
          }
          .width(36)
          .height(36)
          .justifyContent(FlexAlign.Center)
          .borderRadius(18)
          .onClick(() => {
            this.listEdit(index);
          })
          Row() {
            Glyph({ icon: $r('app.media.ic_delete'), iconSize: 18, tint: this.theme.colors.error })
          }
          .width(36)
          .height(36)
          .justifyContent(FlexAlign.Center)
          .borderRadius(18)
          .onClick(() => {
            this.listDelete(index);
          })
        }
        .width('100%')
        .padding({ left: 12, right: 4, top: 4, bottom: 4 })
        .borderRadius(14)
        .backgroundColor(this.editIndex === index ? this.theme.colors.surfaceContainerHigh : this.theme.colors.surfaceContainer)
        .alignItems(VerticalAlign.Center)
      }, (item: string, index: number) => index + ':' + item)

      Row({ space: 8 }) {
        TextInput({ text: this.addText, placeholder: this.sheetField.placeholder !== '' ? this.sheetField.placeholder : Strings.t(K.add) })
          .type(this.listTargetNumeric() ? InputType.Number : InputType.Normal)
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurface)
          .placeholderColor(this.theme.colors.onSurfaceVariant)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .borderRadius(12)
          .height(44)
          .layoutWeight(1)
          .onChange((v: string) => {
            this.addText = v;
          })
        ActionButton({
          label: this.editIndex >= 0 ? Strings.t(K.save) : Strings.t(K.add),
          variant: 'tonal',
          onTap: () => {
            this.listAdd();
          }
        })
      }
      .width('100%')
      .margin({ top: 6 })
      .alignItems(VerticalAlign.Center)

      if (this.sheetError !== '') {
        Text(this.sheetError)
          .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
          .fontColor(this.theme.colors.error)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
          .width('100%')
      }
      ActionButton({
        label: Strings.t(K.done),
        variant: 'filled',
        stretch: true,
        onTap: () => {
          this.listCommit();
        }
      })
    }
    .width('100%')
  }

  @Builder
  mapSheet() {
    Column({ space: 8 }) {
      if (this.draftKeys.length === 0) {
        Text(Strings.t(K.none))
          .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ top: 8, bottom: 8 })
      }
      ForEach(this.draftKeys, (key: string, index: number) => {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(key)
              .fontSize(this.theme.scaled(ThemeType.BODY))
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.draftValues[index])
              .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Row() {
            Glyph({ icon: $r('app.media.ic_edit'), iconSize: 18, tint: this.theme.colors.onSurfaceVariant })
          }
          .width(36)
          .height(36)
          .justifyContent(FlexAlign.Center)
          .borderRadius(18)
          .onClick(() => {
            this.mapEdit(index);
          })
          Row() {
            Glyph({ icon: $r('app.media.ic_delete'), iconSize: 18, tint: this.theme.colors.error })
          }
          .width(36)
          .height(36)
          .justifyContent(FlexAlign.Center)
          .borderRadius(18)
          .onClick(() => {
            this.mapDelete(index);
          })
        }
        .width('100%')
        .padding({ left: 12, right: 4, top: 6, bottom: 6 })
        .borderRadius(14)
        .backgroundColor(this.editIndex === index ? this.theme.colors.surfaceContainerHigh : this.theme.colors.surfaceContainer)
        .alignItems(VerticalAlign.Center)
      }, (key: string, index: number) => index + ':' + key + '=' + this.draftValues[index])

      Column({ space: 6 }) {
        TextInput({ text: this.addKey, placeholder: Strings.t(K.key) })
          .fontSize(this.theme.scaled(ThemeType.BODY))
          .fontColor(this.theme.colors.onSurface)
          .placeholderColor(this.theme.colors.onSurfaceVariant)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .borderRadius(12)
          .height(44)
          .width('100%')
          .onChange((v: string) => {
            this.addKey = v;
          })
        Row({ space: 8 }) {
          TextInput({ text: this.addValue, placeholder: Strings.t(K.value) })
            .fontSize(this.theme.scaled(ThemeType.BODY))
            .fontColor(this.theme.colors.onSurface)
            .placeholderColor(this.theme.colors.onSurfaceVariant)
            .backgroundColor(this.theme.colors.surfaceContainer)
            .borderRadius(12)
            .height(44)
            .layoutWeight(1)
            .onChange((v: string) => {
              this.addValue = v;
            })
          ActionButton({
            label: this.editIndex >= 0 ? Strings.t(K.save) : Strings.t(K.add),
            variant: 'tonal',
            onTap: () => {
              this.mapAdd();
            }
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .margin({ top: 6 })

      if (this.sheetError !== '') {
        Text(this.sheetError)
          .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
          .fontColor(this.theme.colors.error)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
          .width('100%')
      }
      ActionButton({
        label: Strings.t(K.done),
        variant: 'filled',
        stretch: true,
        onTap: () => {
          this.mapCommit();
        }
      })
    }
    .width('100%')
  }

  @Builder
  nestedSheet() {
    Column({ space: 6 }) {
      ForEach(this.sheetField.children, (child: FormField, index: number) => {
        if (child.kind === 'list') {
          ListRow({
            title: child.title,
            subtitle: child.hint,
            value: formListSummary(child.list),
            onTap: () => {
              this.openNestedChildList(index);
            }
          })
        } else if (child.kind === 'select' || child.kind === 'segmented') {
          Column({ space: 4 }) {
            Text(child.title)
              .fontSize(this.theme.scaled(ThemeType.BODY))
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
              .width('100%')
            SegmentedControl({
              options: this.optionLabels(child),
              values: this.optionValues(child),
              selected: child.choice,
              onSelect: (v: string) => {
                this.nestedChildChoice(index, v);
              }
            })
            if (child.hint !== '') {
              Text(child.hint)
                .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
                .width('100%')
            }
          }
          .width('100%')
          .padding({ left: 4, right: 4, top: 8, bottom: 8 })
          .alignItems(HorizontalAlign.Start)
        } else if (child.kind === 'switch') {
          SwitchRow({
            title: child.title,
            subtitle: child.hint,
            isOn: child.boolValue,
            onToggle: (v: boolean) => {
              const c: FormField = cloneFormField(child);
              c.boolValue = v;
              this.sheetField = replaceFormChild(this.sheetField, c);
            }
          })
        }
      }, (child: FormField, index: number) => child.id + ':' + child.choice + ':' + child.list.join('\u0001') + ':' + (child.boolValue ? '1' : '0'))
      ActionButton({
        label: Strings.t(K.done),
        variant: 'filled',
        stretch: true,
        onTap: () => {
          this.nestedCommit();
        }
      })
    }
    .width('100%')
  }

  @Builder
  sheetBody() {
    if (this.sheetMode === 'select') {
      this.selectSheet()
    } else if (this.sheetMode === 'list') {
      this.listSheet()
    } else if (this.sheetMode === 'map') {
      this.mapSheet()
    } else if (this.sheetMode === 'nested') {
      this.nestedSheet()
    }
  }

  build() {
    Stack() {
      Scroll() {
        Column() {
          ForEach(this.fields, (f: FormField, index: number) => {
            this.fieldItem(f, index)
          }, (f: FormField) => this.fieldKey(f))
        }
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      BottomSheet({
        visible: $sheetVisible,
        title: this.sheetField.title,
        maxHeightRatio: 0.8
      }) {
        this.sheetBody()
      }
    }
    .width('100%')
    .height('100%')
  }
}
