/**
 * OverridePage — generic FlClash-style override editor for one section
 * (dns | sniffer | ntp | tun | general) of one profile.
 *
 * Shows the picked override entries as form rows (components/form/FormFields)
 * and an "Override entries" sheet listing every key of the section: tap an
 * unpicked key to add it with its FlClash default value, tap a picked key to
 * remove it. Values are stored through OverrideState (filesDir/overrides.json)
 * and leave as the Recipe `patch` via getOverridePatch(profileId).
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { FormField, FormOption, replaceFormField, FIELD_SWITCH, FIELD_TEXT, FIELD_NUMBER,
  FIELD_SEGMENTED, FIELD_SELECT, FIELD_LIST, FIELD_MAP, FIELD_NESTED } from '../form/FormTypes';
import { FormFields } from '../form/FormFields';
import { OverrideState, OVERRIDE_DEFAULT_PROFILE } from '../../services/state/OverrideState';
import { OverrideKeySpec, overrideSpecs, overrideDefaults, isTunNumericListKey }
  from '../../services/models/ConfigModels';
import { ActionButton } from '../common/ActionButton';
import { BottomSheet } from '../common/Sheet';
import { SettingsSection, SettingsDivider, SettingsCheckRow } from './SettingsKit';

// ---- spec <-> FormField conversion (shared with GeneralPage / TunPage) -------

/** Localized title of an override key spec. */
export function overrideSpecTitle(spec: OverrideKeySpec): string {
  return spec.labelKey !== '' ? Strings.t(spec.labelKey) : spec.label;
}

/** Localized hint of an override key spec ('' when none). */
export function overrideSpecHint(spec: OverrideKeySpec): string {
  return spec.hintKey !== '' ? Strings.t(spec.hintKey) : '';
}

/** string[] view of a stored override value (array → String(item)). */
export function overrideStringList(value: Object | null): string[] {
  const out: string[] = [];
  if (value !== null && Array.isArray(value)) {
    const arr = value as Object[];
    for (let i = 0; i < arr.length; i++) {
      out.push(String(arr[i]));
    }
  }
  return out;
}

function overrideStringMap(value: Object | null): FormField {
  const f: FormField = new FormField();
  if (value !== null && typeof value === 'object' && !Array.isArray(value)) {
    const rec = value as Record<string, Object>;
    const keys: string[] = Object.keys(rec);
    for (let i = 0; i < keys.length; i++) {
      f.mapKeys.push(keys[i]);
      f.mapValues.push(String(rec[keys[i]]));
    }
  }
  return f;
}

/** Children of a nested `sniffer.sniff.<PROTO>` field: ports (list) + override-destination. */
export function sniffChildren(key: string, value: Object | null): FormField[] {
  const portsField: FormField = new FormField();
  portsField.id = key + '.ports';
  portsField.kind = FIELD_LIST;
  portsField.title = 'Ports';
  portsField.numeric = true;
  const od: FormField = new FormField();
  od.id = key + '.override-destination';
  od.kind = FIELD_SELECT;
  od.title = Strings.t(K.overrideDestination);
  od.options = [new FormOption('Inherit', 'inherit'), new FormOption('True', 'true'),
    new FormOption('False', 'false')];
  od.choice = 'inherit';
  if (value !== null && typeof value === 'object') {
    const rec = value as Record<string, Object>;
    portsField.list = overrideStringList(rec['ports']);
    const raw: Object | undefined = rec['override-destination'];
    if (raw === true) {
      od.choice = 'true';
    } else if (raw === false) {
      od.choice = 'false';
    }
  }
  return [portsField, od];
}

/** Builds the editable FormField of an override key from its stored value. */
export function overrideFormField(spec: OverrideKeySpec, value: Object | null): FormField {
  const f: FormField = new FormField();
  f.id = spec.key;
  f.kind = spec.kind;
  f.title = overrideSpecTitle(spec);
  f.hint = overrideSpecHint(spec);
  f.group = spec.group;
  f.picked = true;
  f.editable = true;
  if (spec.kind === FIELD_SWITCH) {
    f.boolValue = value === true;
  } else if (spec.kind === FIELD_TEXT) {
    f.text = (value !== null && value !== undefined) ? String(value) : '';
  } else if (spec.kind === FIELD_NUMBER) {
    f.text = (value !== null && value !== undefined) ? String(value) : '';
  } else if (spec.kind === FIELD_SEGMENTED || spec.kind === FIELD_SELECT) {
    const opts: FormOption[] = [];
    for (let i = 0; i < spec.options.length; i++) {
      const lbl: string = i < spec.optionLabels.length ? spec.optionLabels[i] : spec.options[i];
      opts.push(new FormOption(lbl, spec.options[i]));
    }
    f.options = opts;
    f.choice = value !== null && value !== undefined ? String(value) : (spec.options.length > 0 ? spec.options[0] : '');
  } else if (spec.kind === FIELD_LIST) {
    f.list = overrideStringList(value);
    f.numeric = spec.numericList || isTunNumericListKey(spec.key);
  } else if (spec.kind === FIELD_MAP) {
    const m: FormField = overrideStringMap(value);
    f.mapKeys = m.mapKeys;
    f.mapValues = m.mapValues;
  } else if (spec.kind === FIELD_NESTED) {
    f.children = sniffChildren(spec.key, value);
  }
  return f;
}

/** Value to store (OverrideState) for an edited FormField. */
export function overrideValueOf(field: FormField): Object {
  if (field.kind === FIELD_SWITCH) {
    return field.boolValue;
  }
  if (field.kind === FIELD_TEXT) {
    return field.text;
  }
  if (field.kind === FIELD_NUMBER) {
    const n: number = Number(field.text);
    return isFinite(n) ? Math.floor(n) : 0;
  }
  if (field.kind === FIELD_SEGMENTED || field.kind === FIELD_SELECT) {
    return field.choice;
  }
  if (field.kind === FIELD_LIST) {
    return field.list.slice();
  }
  if (field.kind === FIELD_MAP) {
    const m: Record<string, Object> = {};
    for (let i = 0; i < field.mapKeys.length; i++) {
      m[field.mapKeys[i]] = i < field.mapValues.length ? field.mapValues[i] : '';
    }
    return m;
  }
  if (field.kind === FIELD_NESTED) {
    const out: Record<string, Object> = {};
    for (let i = 0; i < field.children.length; i++) {
      const c: FormField = field.children[i];
      if (c.kind === FIELD_LIST) {
        out['ports'] = c.list.slice();
      } else if (c.kind === FIELD_SELECT) {
        if (c.choice === 'true') {
          out['override-destination'] = true;
        } else if (c.choice === 'false') {
          out['override-destination'] = false;
        }
      }
    }
    return out;
  }
  return '';
}

/** FlClash default value of an override key (for newly picked entries). */
export function overrideDefaultValue(section: string, spec: OverrideKeySpec): Object {
  if (spec.kind === FIELD_NESTED) {
    return '';
  }
  const defaults: Record<string, Object> = overrideDefaults(section);
  const v: Object | undefined = defaults[spec.key];
  if (v === undefined) {
    return spec.kind === FIELD_LIST ? [] : '';
  }
  return v;
}

/** Section description line (FlClash `*OverrideDesc`). */
export function overrideSectionDescription(section: string): string {
  if (section === 'dns') {
    return Strings.t(K.dnsOverrideDesc);
  }
  if (section === 'tun') {
    return Strings.t(K.tunOverrideDesc);
  }
  if (section === 'general') {
    return Strings.t(K.generalOverrideDesc);
  }
  return '';
}

// ---------------------------------------------------------------------------

@Component
export struct OverridePage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  /** dns | sniffer | ntp | tun | general */
  @Prop section: string = 'dns';
  /** Profile id ('' = OVERRIDE_DEFAULT_PROFILE). */
  @Prop profileId: string = '';
  @State fields: FormField[] = [];
  @State allSpecs: OverrideKeySpec[] = [];
  @State pickedKeys: string[] = [];
  @State salt: string = '0';
  @State sheetVisible: boolean = false;
  @State message: string = '';
  private store: OverrideState = OverrideState.get();

  aboutToAppear(): void {
    this.allSpecs = overrideSpecs(this.section);
    this.reload();
  }

  private pid(): string {
    return this.profileId !== '' ? this.profileId : OVERRIDE_DEFAULT_PROFILE;
  }

  private reload(): void {
    const pid: string = this.pid();
    const out: FormField[] = [];
    const picked: string[] = [];
    for (let i = 0; i < this.allSpecs.length; i++) {
      const spec: OverrideKeySpec = this.allSpecs[i];
      const v: Object | null = this.store.get(pid, spec.key);
      if (v !== null) {
        out.push(overrideFormField(spec, v));
        picked.push(spec.key);
      }
    }
    this.fields = out;
    this.pickedKeys = picked;
    this.salt = String(Number(this.salt) + 1);
  }

  private onFieldChange(next: FormField): void {
    this.store.set(this.pid(), next.id, overrideValueOf(next));
    this.fields = replaceFormField(this.fields, next);
  }

  private toggleKey(spec: OverrideKeySpec): void {
    const pid: string = this.pid();
    if (this.store.has(pid, spec.key)) {
      this.store.remove(pid, spec.key);
    } else {
      this.store.set(pid, spec.key, overrideDefaultValue(this.section, spec));
    }
    this.reload();
  }

  private isPicked(key: string): boolean {
    return this.pickedKeys.indexOf(key) >= 0;
  }

  private title(): string {
    if (this.section === 'dns') {
      return 'DNS';
    }
    if (this.section === 'sniffer') {
      return Strings.t(K.sniffer);
    }
    if (this.section === 'ntp') {
      return 'NTP';
    }
    if (this.section === 'tun') {
      return 'TUN';
    }
    return Strings.t(K.overrideEntries);
  }

  build() {
    Stack() {
      Column() {
        if (this.fields.length === 0) {
          Column({ space: 10 }) {
            Text(Strings.t(K.none))
              .fontSize(this.theme.scaled(17))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .textAlign(TextAlign.Center)
            if (overrideSectionDescription(this.section) !== '') {
              Text(overrideSectionDescription(this.section))
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .lineHeight(this.theme.scaled(17))
                .textAlign(TextAlign.Center)
            }
            ActionButton({
              label: Strings.t(K.addOverrideEntry),
              variant: 'tonal',
              onTap: () => {
                this.sheetVisible = true;
              }
            })
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 32, right: 32, top: 24 })
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
        } else {
          Column() {
            if (overrideSectionDescription(this.section) !== '') {
              Text(overrideSectionDescription(this.section))
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .lineHeight(this.theme.scaled(17))
                .width('100%')
                .padding({ left: 20, right: 20, top: 12, bottom: 6 })
            }
            Column() {
              FormFields({
                fields: this.fields,
                keySalt: this.salt,
                onFieldChange: (next: FormField) => {
                  this.onFieldChange(next);
                }
              })
            }
            .width('100%')
            .layoutWeight(1)
          }
          .width('100%')
          .layoutWeight(1)

          Row() {
            ActionButton({
              label: Strings.t(K.overrideEntries) + ' (' + this.pickedKeys.length + '/' + this.allSpecs.length + ')',
              variant: 'tonal',
              onTap: () => {
                this.sheetVisible = true;
              }
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 8, bottom: 12 })
        }
      }
      .width('100%')
      .height('100%')

      BottomSheet({ visible: $sheetVisible, title: this.title(), maxHeightRatio: 0.85 }) {
        Column() {
          SettingsSection() {
            Column() {
              ForEach(this.allSpecs, (spec: OverrideKeySpec, index: number) => {
                if (index > 0) {
                  SettingsDivider()
                }
                SettingsCheckRow({
                  title: overrideSpecTitle(spec),
                  subtitle: overrideSpecHint(spec),
                  selected: this.isPicked(spec.key),
                  onTap: () => {
                    this.toggleKey(spec);
                  }
                })
              }, (spec: OverrideKeySpec) => spec.key + ':' + (this.isPicked(spec.key) ? '1' : '0'))
            }
            .width('100%')
          }
        }
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
