/**
 * Language selection page (FlClash `_LocaleItem`): follow system or pick one of
 * the 7 locales. Selection immediately re-renders localized strings.
 */
import { ThemeManager, ThemeSnapshot } from '../services/ThemeManager';
import { LocaleInfo, Strings, K } from '../services/Strings';
import { SettingsSection, SettingsDivider, SettingsCheckRow } from './settings/SettingsKit';

@Component
export struct LanguagePage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;

  private currentPref(): string {
    return Strings.preferenceValue();
  }

  private choose(code: string): void {
    ThemeManager.get().setLocale(code);
  }

  build() {
    Scroll() {
      Column() {
        SettingsSection({ title: Strings.t(K.language) }) {
          Column() {
            SettingsCheckRow({
              title: Strings.t(K.defaultText),
              selected: this.currentPref() === Strings.SYSTEM,
              onTap: () => {
                this.choose(Strings.SYSTEM);
              }
            })
            ForEach(Strings.supportedLocales(), (loc: LocaleInfo) => {
              SettingsDivider()
              SettingsCheckRow({
                title: loc.label,
                selected: this.currentPref() === loc.code,
                onTap: () => {
                  this.choose(loc.code);
                }
              })
            }, (loc: LocaleInfo) => loc.code + ':' + (this.currentPref() === loc.code ? '1' : '0'))
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 2, bottom: 28 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .backgroundColor(this.theme.colors.background)
  }
}
