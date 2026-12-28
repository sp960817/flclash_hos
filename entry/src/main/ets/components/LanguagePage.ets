/**
 * Language selection page (FlClash `_LocaleItem`): follow system or pick one of
 * the 7 locales. Selection immediately re-renders localized strings.
 */
import { ThemeManager, ThemeSnapshot } from '../services/ThemeManager';
import { LocaleInfo, Strings, K } from '../services/Strings';
import { Card } from './common/Card';
import { SectionHeader } from './common/SectionHeader';
import { Glyph } from './common/Glyph';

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

  @Builder
  optionRow(code: string, label: string) {
    Row({ space: 12 }) {
      Text(label)
        .fontSize(this.theme.scaled(16))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
      if (this.currentPref() === code) {
        Glyph({ icon: $r('app.media.ic_check'), iconSize: 20, tint: this.theme.colors.primary })
      }
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 14, bottom: 14 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.choose(code);
    })
  }

  build() {
    Scroll() {
      Column() {
        SectionHeader({ title: Strings.t(K.language) })
        Card() {
          Column() {
            this.optionRow(Strings.SYSTEM, Strings.t(K.auto))
            Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
            ForEach(Strings.supportedLocales(), (loc: LocaleInfo) => {
              this.optionRow(loc.code, loc.label)
              Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
            }, (loc: LocaleInfo) => loc.code)
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .backgroundColor(this.theme.colors.background)
  }
}
