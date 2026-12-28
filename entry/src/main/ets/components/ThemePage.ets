/**
 * Theme page — port of FlClash v0.9.7 `lib/views/theme.dart` items: live
 * preview, theme mode, pure black, theme color (palette + custom hex + reset),
 * color style, bottom bar style, tab animation, Liquid Glass, sidebar blur,
 * filled prefix icons, font family, text scaling.
 *
 * HarmonyOS notes:
 *  - liquidGlass persists in ThemeManager prefs (same config key as FlClash)
 *    but has no ArkUI visual yet.
 *  - sidebarBlur is a desktop (macOS/Windows) item in FlClash: shown disabled
 *    with a platform hint; the pref stays in ThemeManager prefs.
 *  - filledPrefixIcons is live: ListRow's leading Glyph draws a filled tile
 *    when it is on (see components/common/Glyph.ets `prefix`).
 */
import {
  MAX_TEXT_SCALE,
  MIN_TEXT_SCALE,
  ThemeManager,
  ThemeSnapshot,
  normalizeHexColor
} from '../services/ThemeManager';
import { Strings, K } from '../services/Strings';
import { Card } from './common/Card';
import { SectionHeader } from './common/SectionHeader';
import { SegmentedControl } from './common/SegmentedControl';
import { SwitchRow } from './common/SwitchRow';
import { FormRow } from './common/FormRow';
import { ActionButton } from './common/ActionButton';
import { AppDialog } from './common/Dialog';
import { Glyph } from './common/Glyph';

@Component
export struct ThemePage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State customColor: string = '';
  @State showReset: boolean = false;

  private manager(): ThemeManager {
    return ThemeManager.get();
  }

  private canAddColor(): boolean {
    return normalizeHexColor(this.customColor) !== '';
  }

  private addColor(): void {
    const norm: string = normalizeHexColor(this.customColor);
    if (norm === '') {
      return;
    }
    this.manager().setPrimaryColor(norm);
    this.customColor = '';
  }

  private scalePercent(): string {
    return Math.round(this.theme.textScale * 100).toString() + '%';
  }

  @Builder
  previewCard() {
    Card({ fill: 'container' }) {
      Column({ space: 10 }) {
        Text(Strings.t(K.preview))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
        Text(Strings.t(K.textScalePreview))
          .fontSize(this.theme.scaled(15))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
        Row({ space: 8 }) {
          Text(Strings.t(K.save))
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.onPrimary)
            .padding({ left: 16, right: 16, top: 8, bottom: 8 })
            .borderRadius(18)
            .backgroundColor(this.theme.colors.primary)
          Text(Strings.t(K.cancel))
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.onPrimaryContainer)
            .padding({ left: 16, right: 16, top: 8, bottom: 8 })
            .borderRadius(18)
            .backgroundColor(this.theme.colors.primaryContainer)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  colorSection() {
    Card() {
      Column() {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.theme.primaryColors, (color: string) => {
            Stack({ alignContent: Alignment.Center }) {
              Circle()
                .width(40)
                .height(40)
                .fill(color)
              if (color === this.theme.primaryColor) {
                Glyph({ icon: $r('app.media.ic_check'), iconSize: 20, tint: '#FFFFFF' })
              }
            }
            .width(48)
            .height(48)
            .margin({ right: 8, bottom: 8 })
            .borderRadius(24)
            .border({
              width: color === this.theme.primaryColor ? 2 : 0,
              color: this.theme.colors.onSurface
            })
            .onClick(() => {
              this.manager().setPrimaryColor(color);
            })
          }, (color: string) => color)
        }
        .width('100%')

        Row({ space: 8 }) {
          Column() {
            FormRow({
              label: Strings.t(K.customColor),
              text: this.customColor,
              placeholder: '#RRGGBB',
              onTextChange: (value: string) => {
                this.customColor = value;
              }
            })
          }
          .layoutWeight(1)
          ActionButton({
            label: Strings.t(K.add),
            variant: 'tonal',
            isEnabled: this.canAddColor(),
            onTap: () => {
              this.addColor();
            }
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Scroll() {
        Column({ space: 12 }) {
          this.previewCard()

          SectionHeader({ title: Strings.t(K.themeMode) })
          Card() {
            SegmentedControl({
              options: [Strings.t(K.auto), Strings.t(K.light), Strings.t(K.dark)],
              values: ['system', 'light', 'dark'],
              selected: this.theme.themeMode,
              onSelect: (value: string) => {
                this.manager().setThemeMode(value);
              }
            })
          }

          Card() {
            SwitchRow({
              title: Strings.t(K.pureBlackMode),
              isOn: this.theme.pureBlack,
              onToggle: (value: boolean) => {
                this.manager().setPureBlack(value);
              }
            })
          }

          SectionHeader({
            title: Strings.t(K.themeColor),
            action: Strings.t(K.reset),
            onAction: () => {
              this.showReset = true;
            }
          })
          this.colorSection()

          SectionHeader({ title: Strings.t(K.colorStyle) })
          Card() {
            SegmentedControl({
              options: [Strings.t(K.vividStyle), Strings.t(K.softStyle), Strings.t(K.monochromeScheme)],
              values: ['vivid', 'soft', 'monochrome'],
              selected: this.theme.colorStyle,
              onSelect: (value: string) => {
                this.manager().setColorStyle(value);
              }
            })
          }

          SectionHeader({ title: Strings.t(K.navigationBarStyle) })
          Card() {
            SegmentedControl({
              options: [Strings.t(K.floating), Strings.t(K.docked)],
              values: ['floating', 'docked'],
              selected: this.theme.navigationBarStyle,
              onSelect: (value: string) => {
                this.manager().setNavigationBarStyle(value);
              }
            })
          }

          SectionHeader({ title: Strings.t(K.tabAnimation) })
          Card() {
            SegmentedControl({
              options: [Strings.t(K.slide), Strings.t(K.fade)],
              values: ['slide', 'fade'],
              selected: this.theme.tabAnimation,
              onSelect: (value: string) => {
                this.manager().setTabAnimation(value);
              }
            })
          }

          SectionHeader({ title: Strings.t(K.liquidGlass) })
          Card() {
            SegmentedControl({
              options: [Strings.t(K.none), Strings.t(K.standard), Strings.t(K.ultra)],
              values: ['none', 'standard', 'ultra'],
              selected: this.theme.liquidGlass,
              onSelect: (value: string) => {
                this.manager().setLiquidGlass(value);
              }
            })
          }

          SectionHeader({ title: Strings.t(K.sidebar) })
          Card() {
            SwitchRow({
              title: Strings.t(K.backgroundBlur),
              subtitle: 'macOS / Windows',
              isOn: this.theme.sidebarBlur,
              interactive: false,
              onToggle: (value: boolean) => {
                this.manager().setSidebarBlur(value);
              }
            })
          }

          SectionHeader({ title: Strings.t(K.listIcons) })
          Card() {
            SwitchRow({
              title: Strings.t(K.filledIcons),
              isOn: this.theme.filledPrefixIcons,
              onToggle: (value: boolean) => {
                this.manager().setFilledPrefixIcons(value);
              }
            })
          }

          SectionHeader({ title: Strings.t(K.fontFamily) })
          Card() {
            FormRow({
              label: Strings.t(K.fontFamily),
              text: this.theme.fontFamily,
              placeholder: Strings.t(K.defaultText),
              onTextChange: (value: string) => {
                this.manager().setFontFamily(value);
              }
            })
          }

          SectionHeader({ title: Strings.t(K.textScale) })
          Card() {
            Column() {
              SwitchRow({
                title: Strings.t(K.textScale),
                isOn: this.theme.textScaleEnabled,
                onToggle: (value: boolean) => {
                  this.manager().setTextScaleEnabled(value);
                }
              })
              if (this.theme.textScaleEnabled) {
                Row({ space: 12 }) {
                  Text(this.scalePercent())
                    .fontSize(this.theme.scaled(13))
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .width(48)
                  Slider({
                    value: this.theme.textScale,
                    min: MIN_TEXT_SCALE,
                    max: MAX_TEXT_SCALE,
                    step: 0.05,
                    style: SliderStyle.OutSet
                  })
                    .selectedColor(this.theme.colors.primary)
                    .trackColor(this.theme.colors.surfaceContainerHigh)
                    .blockColor(this.theme.colors.primary)
                    .layoutWeight(1)
                    .onChange((value: number, mode: SliderChangeMode) => {
                      if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                        this.manager().setTextScale(value);
                      }
                    })
                }
                .width('100%')
                .padding({ left: 4, right: 4, bottom: 8 })
                .alignItems(VerticalAlign.Center)
              }
            }
            .width('100%')
          }

          Blank().height(16)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: 24 })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      AppDialog({
        show: $showReset,
        title: Strings.t(K.reset),
        message: Strings.t(K.resetTip),
        confirmText: Strings.t(K.reset),
        cancelText: Strings.t(K.cancel),
        destructive: true,
        onConfirm: () => {
          this.manager().resetPrimaryColors();
        }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
