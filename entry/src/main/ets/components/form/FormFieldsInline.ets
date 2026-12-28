/**
 * Inline variant of the form engine (WS2): renders plain rows only
 * (switch / text / number / segmented) with no Scroll and no modal sheets, so
 * it can live inside a page's own Scroll (e.g. the General page's "Core
 * overrides" section). List / map / select / nested fields are skipped here —
 * use FormFields for those.
 */
import { ThemeManager, ThemeSnapshot, ThemeType } from '../../services/ThemeManager';
import { FormField, cloneFormField } from './FormTypes';
import { FormRow } from '../common/FormRow';
import { SwitchRow } from '../common/SwitchRow';
import { SegmentedControl } from '../common/SegmentedControl';

@Component
export struct FormFieldsInline {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @Prop fields: FormField[] = [];
  onFieldChange: (next: FormField) => void = () => {
  };

  private keyOf(f: FormField): string {
    if (f.kind === 'switch') {
      return f.id + '|' + (f.boolValue ? '1' : '0');
    }
    if (f.kind === 'segmented' || f.kind === 'select') {
      return f.id + '|' + f.choice;
    }
    return f.id;
  }

  private labels(f: FormField): string[] {
    const out: string[] = [];
    for (let i = 0; i < f.options.length; i++) {
      out.push(f.options[i].label);
    }
    return out;
  }

  private values(f: FormField): string[] {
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

  @Builder
  row(f: FormField) {
    if (f.kind === 'switch') {
      SwitchRow({
        title: f.title,
        subtitle: f.hint,
        isOn: f.boolValue,
        interactive: f.editable,
        onToggle: (v: boolean) => {
          const c: FormField = cloneFormField(f);
          c.boolValue = v;
          this.onFieldChange(c);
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
          this.onFieldChange(c);
        }
      })
    } else if (f.kind === 'number') {
      FormRow({
        label: f.title,
        text: f.text,
        placeholder: f.placeholder,
        hint: f.hint,
        numeric: true,
        editable: f.editable,
        onTextChange: (v: string) => {
          const c: FormField = cloneFormField(f);
          c.text = this.digitsOnly(v);
          this.onFieldChange(c);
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
          options: this.labels(f),
          values: this.values(f),
          selected: f.choice,
          onSelect: (v: string) => {
            const c: FormField = cloneFormField(f);
            c.choice = v;
            this.onFieldChange(c);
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
    }
  }

  build() {
    Column() {
      ForEach(this.fields, (f: FormField) => {
        this.row(f)
      }, (f: FormField) => this.keyOf(f))
    }
    .width('100%')
  }
}
