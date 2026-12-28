/**
 * Hosts page (S7) — FlClash `HostsItem` (views/config/general.dart).
 * Hosts is a profile-level override: the map is stored per profile
 * (OverrideState key 'hosts') and leaves as a Recipe patch
 * `{op:'merge', path:'/hosts', value:{domain: ['1.2.3.4', ...]}}` (see
 * getOverridePatch). Editing is the form engine's map<string,string> editor.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { OverrideState, OVERRIDE_DEFAULT_PROFILE } from '../../services/state/OverrideState';
import { FormField, FIELD_MAP } from '../form/FormTypes';
import { FormFields } from '../form/FormFields';

@Component
export struct HostsPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop profileId: string = '';
  @State fields: FormField[] = [];
  @State salt: string = '0';
  private store: OverrideState = OverrideState.get();

  aboutToAppear(): void {
    this.reload();
  }

  private pid(): string {
    return this.profileId !== '' ? this.profileId : OVERRIDE_DEFAULT_PROFILE;
  }

  private reload(): void {
    const hosts: Record<string, string> = this.store.hosts(this.pid());
    const f: FormField = new FormField();
    f.id = 'hosts';
    f.kind = FIELD_MAP;
    f.title = 'Hosts';
    f.hint = Strings.t(K.itemsCount, [Object.keys(hosts).length]);
    f.placeholder = '1.2.3.4 5.6.7.8';
    const keys: string[] = Object.keys(hosts);
    for (let i = 0; i < keys.length; i++) {
      f.mapKeys.push(keys[i]);
      f.mapValues.push(hosts[keys[i]]);
    }
    this.fields = [f];
    this.salt = String(Number(this.salt) + 1);
  }

  private onFieldChange(next: FormField): void {
    const rec: Record<string, string> = {};
    for (let i = 0; i < next.mapKeys.length; i++) {
      rec[next.mapKeys[i]] = i < next.mapValues.length ? next.mapValues[i] : '';
    }
    this.store.setHosts(this.pid(), rec);
    next.hint = Strings.t(K.itemsCount, [next.mapKeys.length]);
    this.fields = [next];
  }

  build() {
    Column() {
      Text('Recipe patch: {op:"merge", path:"/hosts", value:{domain:["ip", ...]}} · profile: ' + this.pid())
        .fontSize(this.theme.scaled(13))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(17))
        .width('100%')
        .padding({ left: 20, right: 20, top: 12, bottom: 6 })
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
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
