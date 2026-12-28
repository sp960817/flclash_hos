/**
 * Generic form engine — data types + pure helpers (WS2).
 *
 * The engine renders a flat list of `FormField`s as FlClash-style settings
 * rows: text, number, switch, segmented, select (ordered list picker),
 * list<string> editor (sheet), map<string,string> editor (sheet) and nested
 * field groups (sheet with children: list + select).
 *
 * A field is a plain class instance holding both the spec (kind, title, hint,
 * options) and its current value; pages own `@State fields: FormField[]` and
 * replace the whole array when the engine reports a change through
 * `onFieldChange(next)` (the engine never mutates the array in place).
 */

export const FIELD_TEXT: string = 'text';
export const FIELD_NUMBER: string = 'number';
export const FIELD_SWITCH: string = 'switch';
export const FIELD_SEGMENTED: string = 'segmented';
export const FIELD_SELECT: string = 'select';
export const FIELD_LIST: string = 'list';
export const FIELD_MAP: string = 'map';
export const FIELD_NESTED: string = 'nested';

export class FormOption {
  label: string = '';
  value: string = '';

  constructor(label: string, value: string) {
    this.label = label;
    this.value = value;
  }
}

export class FormField {
  /** Unique id (e.g. 'dns.fallback-filter.geoip'); nested children use `${parentId}.ports`. */
  id: string = '';
  /** FIELD_* constant. */
  kind: string = FIELD_TEXT;
  title: string = '';
  hint: string = '';
  placeholder: string = '';
  masked: boolean = false;
  /** FIELD_TEXT value. */
  text: string = '';
  /** FIELD_SWITCH value. */
  boolValue: boolean = false;
  /** FIELD_SEGMENTED / FIELD_SELECT value. */
  choice: string = '';
  /** FIELD_LIST value. */
  list: string[] = [];
  /** FIELD_MAP keys / values (parallel arrays, same length). */
  mapKeys: string[] = [];
  mapValues: string[] = [];
  /** FIELD_SEGMENTED / FIELD_SELECT options. */
  options: FormOption[] = [];
  /** FIELD_NESTED children (rendered in a sub-sheet). */
  children: FormField[] = [];
  /** true when this field is an override entry that is included in the patch. */
  picked: boolean = false;
  /** list items must be numeric (uids, ports). */
  numeric: boolean = false;
  /** trailing unit shown after a number e.g. 'ms'. */
  unit: string = '';
  /** false = value read-only (shown but not editable). */
  editable: boolean = true;
  /** group caption rendered above the field when non-empty. */
  group: string = '';
}

/** Deep copy of a field (ArkTS has no object spread on class instances). */
export function cloneFormField(f: FormField): FormField {
  const c: FormField = new FormField();
  c.id = f.id;
  c.kind = f.kind;
  c.title = f.title;
  c.hint = f.hint;
  c.placeholder = f.placeholder;
  c.masked = f.masked;
  c.text = f.text;
  c.boolValue = f.boolValue;
  c.choice = f.choice;
  c.list = f.list.slice();
  c.mapKeys = f.mapKeys.slice();
  c.mapValues = f.mapValues.slice();
  const opts: FormOption[] = [];
  for (let i = 0; i < f.options.length; i++) {
    opts.push(new FormOption(f.options[i].label, f.options[i].value));
  }
  c.options = opts;
  const kids: FormField[] = [];
  for (let i = 0; i < f.children.length; i++) {
    kids.push(cloneFormField(f.children[i]));
  }
  c.children = kids;
  c.picked = f.picked;
  c.numeric = f.numeric;
  c.unit = f.unit;
  c.editable = f.editable;
  c.group = f.group;
  return c;
}

export function formField(id: string, kind: string, title: string): FormField {
  const f: FormField = new FormField();
  f.id = id;
  f.kind = kind;
  f.title = title;
  return f;
}

/** Label of the currently selected option of a segmented/select field. */
export function formChoiceLabel(f: FormField): string {
  for (let i = 0; i < f.options.length; i++) {
    if (f.options[i].value === f.choice) {
      return f.options[i].label;
    }
  }
  return f.choice;
}

/** '3 items' / the single item when short. */
export function formListSummary(list: string[]): string {
  if (list.length === 0) {
    return '';
  }
  if (list.length === 1) {
    return list[0];
  }
  return list.length + ' items';
}

export function formMapSummary(keys: string[]): string {
  if (keys.length === 0) {
    return '';
  }
  if (keys.length === 1) {
    return keys[0];
  }
  return keys.length + ' items';
}

/** True when every item of a numeric list is a valid non-negative integer. */
export function isNumericList(list: string[]): boolean {
  for (let i = 0; i < list.length; i++) {
    const s: string = list[i].trim();
    if (s === '' || !/^[0-9]+$/.test(s)) {
      return false;
    }
  }
  return true;
}

/** Replaces `item` inside `fields` (by id) with `next`; returns a new array. */
export function replaceFormField(fields: FormField[], next: FormField): FormField[] {
  const out: FormField[] = [];
  for (let i = 0; i < fields.length; i++) {
    if (fields[i].id === next.id) {
      out.push(next);
    } else {
      out.push(fields[i]);
    }
  }
  return out;
}

/** Replaces one nested child (by id) inside a nested field; returns a new field. */
export function replaceFormChild(parent: FormField, child: FormField): FormField {
  const next: FormField = cloneFormField(parent);
  for (let i = 0; i < next.children.length; i++) {
    if (next.children[i].id === child.id) {
      next.children[i] = cloneFormField(child);
    }
  }
  return next;
}
