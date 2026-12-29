/**
 * Theme page — port of FlClash v0.9.7 `lib/views/theme.dart`:
 *   live summary preview (Aa + color style / navigation bar / text scale
 *   capsules with a mini phone sketch), theme mode (auto/light/dark preview
 *   choices), pure black (standard/pure black choices), theme color (44 pt
 *   swatches, custom hex, color style: vivid/tinted/soft/monochrome),
 *   navigation bar style, tab animation, Liquid Glass, sidebar blur
 *   (desktop-only: shown disabled with a hint), filled prefix icons, font
 *   family, text scale (follow system / custom + preview + slider).
 *
 * HarmonyOS notes:
 *  - liquidGlass now drives the API 26 immersive system material on the
 *    floating bottom tab bar (standard → regular, ultra → ultra thick), with
 *    a solid-surface fallback on devices without material support.
 *  - sidebarBlur is a desktop (macOS/Windows) item in FlClash: shown disabled
 *    with a platform hint; the pref stays in ThemeManager prefs.
 *  - filledPrefixIcons is live: ListRow's leading Glyph draws a filled 30 dp
 *    tile when it is on (see components/common/Glyph.ets `prefix`).
 */
import {
  MAX_TEXT_SCALE,
  MIN_TEXT_SCALE,
  ThemeManager,
  ThemeSnapshot,
  ThemeSpace,
  ThemeType,
  contrastInk,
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
import { BottomSheet } from './common/Sheet';

@Component
export struct ThemePage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State customColor: string = '';
  @State showReset: boolean = false;
  @State colorStyleSheet: boolean = false;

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

  private styleValues(): string[] {
    return ['vivid', 'tinted', 'soft', 'monochrome'];
  }

  private styleLabel(style: string): string {
    if (style === 'tinted') {
      return Strings.t(K.tintedStyle);
    }
    if (style === 'soft') {
      return Strings.t(K.softStyle);
    }
    if (style === 'monochrome') {
      return Strings.t(K.monochromeScheme);
    }
    return Strings.t(K.vividStyle);
  }

  private navLabel(): string {
    return this.theme.navFloating() ? Strings.t(K.floating) : Strings.t(K.docked);
  }

  private fontLabel(): string {
    return this.theme.fontFamily !== '' ? this.theme.fontFamily : Strings.t(K.defaultText);
  }

  private checkTint(hex: string): string {
    const norm: string = normalizeHexColor(hex);
    if (norm === '') {
      return '#FFFFFF';
    }
    return contrastInk(norm);
  }

  private choiceSelected(group: string, value: string): boolean {
    const t: ThemeSnapshot = this.theme;
    if (group === 'mode') {
      return t.themeMode === value;
    }
    if (group === 'pureBlack') {
      return t.pureBlack === (value === '1');
    }
    if (group === 'nav') {
      return t.navigationBarStyle === value;
    }
    if (group === 'tab') {
      return t.tabAnimation === value;
    }
    if (group === 'glass') {
      return t.liquidGlass === value;
    }
    return false;
  }

  private pickChoice(group: string, value: string): void {
    if (group === 'mode') {
      this.manager().setThemeMode(value);
    } else if (group === 'pureBlack') {
      this.manager().setPureBlack(value === '1');
    } else if (group === 'nav') {
      this.manager().setNavigationBarStyle(value);
    } else if (group === 'tab') {
      this.manager().setTabAnimation(value);
    } else if (group === 'glass') {
      this.manager().setLiquidGlass(value);
    }
  }

  // ---- live preview -------------------------------------------------------

  @Builder
  miniPhone() {
    Column() {
      Row() {
        Row()
          .width(26)
          .height(5)
          .borderRadius(2.5)
          .backgroundColor(this.theme.colors.onSurface)
          .opacity(0.75)
        Row()
          .width(14)
          .height(14)
          .borderRadius(7)
          .backgroundColor(this.theme.colors.primaryContainer)
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)
      .alignItems(VerticalAlign.Center)
      .padding({ left: 8, right: 8, top: 10 })

      Column({ space: 5 }) {
        Row()
          .width(34)
          .height(6)
          .borderRadius(3)
          .backgroundColor(this.theme.colors.onSurface)
          .opacity(0.8)
        Row()
          .width(52)
          .height(5)
          .borderRadius(2.5)
          .backgroundColor(this.theme.colors.onSurfaceVariant)
          .opacity(0.5)
        Row()
          .width(28)
          .height(15)
          .borderRadius(7.5)
          .backgroundColor(this.theme.colors.primary)
          .margin({ top: 3 })
      }
      .width('100%')
      .padding(8)
      .margin({ top: 8 })
      .borderRadius(12)
      .backgroundColor(this.theme.colors.surface)
      .alignItems(HorizontalAlign.Start)

      Row({ space: 6 }) {
        Row()
          .width(14)
          .height(14)
          .borderRadius(7)
          .backgroundColor(this.theme.colors.surfaceContainer)
        Column({ space: 3 }) {
          Row()
            .width(34)
            .height(4)
            .borderRadius(2)
            .backgroundColor(this.theme.colors.onSurface)
            .opacity(0.6)
          Row()
            .width(22)
            .height(4)
            .borderRadius(2)
            .backgroundColor(this.theme.colors.onSurfaceVariant)
            .opacity(0.4)
        }
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 8 })
      .alignItems(VerticalAlign.Center)

      Blank()

      if (this.theme.navFloating()) {
        Row() {
          Row()
            .width(5)
            .height(5)
            .borderRadius(2.5)
            .backgroundColor(this.theme.colors.primary)
          Row()
            .width(5)
            .height(5)
            .borderRadius(2.5)
            .backgroundColor(this.theme.colors.onSurfaceVariant)
            .opacity(0.4)
          Row()
            .width(5)
            .height(5)
            .borderRadius(2.5)
            .backgroundColor(this.theme.colors.onSurfaceVariant)
            .opacity(0.4)
          Row()
            .width(5)
            .height(5)
            .borderRadius(2.5)
            .backgroundColor(this.theme.colors.onSurfaceVariant)
            .opacity(0.4)
        }
        .width('82%')
        .height(20)
        .justifyContent(FlexAlign.SpaceEvenly)
        .alignItems(VerticalAlign.Center)
        .borderRadius(10)
        .backgroundColor(this.theme.floatingColor())
        .margin({ bottom: 8 })
      } else {
        Row() {
          Row()
            .width(5)
            .height(5)
            .borderRadius(2.5)
            .backgroundColor(this.theme.colors.primary)
          Row()
            .width(5)
            .height(5)
            .borderRadius(2.5)
            .backgroundColor(this.theme.colors.onSurfaceVariant)
            .opacity(0.4)
          Row()
            .width(5)
            .height(5)
            .borderRadius(2.5)
            .backgroundColor(this.theme.colors.onSurfaceVariant)
            .opacity(0.4)
          Row()
            .width(5)
            .height(5)
            .borderRadius(2.5)
            .backgroundColor(this.theme.colors.onSurfaceVariant)
            .opacity(0.4)
        }
        .width('100%')
        .height(20)
        .justifyContent(FlexAlign.SpaceEvenly)
        .alignItems(VerticalAlign.Center)
        .backgroundColor(this.theme.floatingColor())
      }
    }
    .width(104)
    .height(172)
    .alignItems(HorizontalAlign.Center)
    .borderRadius(20)
    .clip(true)
    .backgroundColor(this.theme.colors.background)
    .shadow({ radius: 14, color: '#1F000000', offsetY: 4 })
  }

  @Builder
  summaryCapsule(label: string, dotColor: string) {
    Row({ space: 6 }) {
      if (dotColor !== '') {
        Row()
          .width(14)
          .height(14)
          .borderRadius(7)
          .backgroundColor(dotColor)
      }
      Text(label)
        .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(ThemeType.LINE_FOOTNOTE))
        .maxLines(1)
    }
    .height(32)
    .padding({ left: 12, right: 12 })
    .margin({ right: 8, bottom: 8 })
    .borderRadius(16)
    .backgroundColor(this.theme.colors.surfaceContainer)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  previewCard() {
    Card({ inset: 16 }) {
      Row({ space: 16 }) {
        this.miniPhone()
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text('Aa')
              .fontSize(this.theme.scaled(ThemeType.DISPLAY))
              .fontWeight(FontWeight.Bold)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
            Text(this.fontLabel())
              .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Bottom)

          Flex({ wrap: FlexWrap.Wrap }) {
            this.summaryCapsule(this.styleLabel(this.theme.colorStyle), this.theme.colors.primary)
            this.summaryCapsule(this.navLabel(), '')
            this.summaryCapsule(this.scalePercent(), '')
          }
          .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
  }

  // ---- preview choice rows ------------------------------------------------

  @Builder
  miniThumb(kind: string) {
    if (kind === 'system') {
      Stack() {
        Row() {
          Column().width('50%').height('100%').backgroundColor('#F4F5F7')
          Column().width('50%').height('100%').backgroundColor('#191A1C')
        }
        .width('100%')
        .height('100%')

        Column() {
          Column({ space: 2 }) {
            Row().width(14).height(4).borderRadius(2).backgroundColor('#FFFFFF')
            Row().width(8).height(8).borderRadius(4).backgroundColor(this.theme.colors.primary).margin({ top: 2 })
          }
          .padding(4)
          .borderRadius(5)
          .backgroundColor('#D8DADE')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .height('100%')
        .padding({ left: 5, top: 4 })
        .alignItems(HorizontalAlign.Start)
        .justifyContent(FlexAlign.Start)
      }
      .width(44)
      .height(30)
      .borderRadius(8)
      .clip(true)
    } else {
      Column() {
        Row() {
          Column({ space: 2 }) {
            Row()
              .width(16)
              .height(4)
              .borderRadius(2)
              .backgroundColor(kind === 'dark' || kind === 'pureBlack' ? '#48494C' : '#FFFFFF')
            Row()
              .width(22)
              .height(4)
              .borderRadius(2)
              .backgroundColor(kind === 'dark' || kind === 'pureBlack' ? '#48494C' : '#FFFFFF')
            Row()
              .width(8)
              .height(8)
              .borderRadius(4)
              .backgroundColor(this.theme.colors.primary)
              .margin({ top: 2 })
          }
          .padding(4)
          .borderRadius(5)
          .backgroundColor(kind === 'dark' || kind === 'pureBlack' ? '#2C2D30' : '#E3E5E8')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .padding({ left: 5, top: 4 })
        .alignItems(VerticalAlign.Top)

        if (kind === 'nav-docked' || kind === 'nav-floating') {
          Row({ space: 3 }) {
            Row().width(4).height(4).borderRadius(2).backgroundColor(this.theme.colors.primary)
            Row().width(4).height(4).borderRadius(2).backgroundColor('#B7BAC0')
            Row().width(4).height(4).borderRadius(2).backgroundColor('#B7BAC0')
          }
          .height(8)
          .width(kind === 'nav-floating' ? 30 : '100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .borderRadius(kind === 'nav-floating' ? 4 : 0)
          .backgroundColor('#FFFFFF')
          .margin({ bottom: kind === 'nav-floating' ? 4 : 0 })
        } else if (kind === 'glass-none' || kind === 'glass-standard' || kind === 'glass-ultra') {
          Row({ space: 3 }) {
            Row().width(4).height(4).borderRadius(2).backgroundColor(this.theme.colors.primary)
            Row().width(4).height(4).borderRadius(2).backgroundColor('#B7BAC0')
            Row().width(4).height(4).borderRadius(2).backgroundColor('#B7BAC0')
          }
          .height(8)
          .width(30)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
          .borderRadius(4)
          .backgroundColor(kind === 'glass-none' ? '#FFFFFF' :
            (kind === 'glass-standard' ? this.theme.colors.surfaceContainer : this.theme.colors.primaryContainer))
          .opacity(kind === 'glass-ultra' ? 0.86 : 0.96)
          .margin({ bottom: 4 })
        } else if (kind === 'tab-slide' || kind === 'tab-fade') {
          Row() {
            Row()
              .width(18)
              .height(7)
              .borderRadius(3)
              .backgroundColor('#FFFFFF')
              .opacity(kind === 'tab-fade' ? 0.55 : 0.9)
            Row()
              .width(18)
              .height(7)
              .borderRadius(3)
              .backgroundColor('#FFFFFF')
              .opacity(kind === 'tab-fade' ? 0.55 : 0.65)
              .margin({ left: kind === 'tab-slide' ? -12 : -6 })
          }
          .width('100%')
          .height(16)
          .justifyContent(FlexAlign.Center)
          .alignItems(VerticalAlign.Center)
        }
      }
      .width(44)
      .height(30)
      .borderRadius(8)
      .clip(true)
      .alignItems(HorizontalAlign.Center)
      .backgroundColor(
        kind === 'pureBlack' ? '#000000' :
          ((kind === 'dark' || kind === 'glass-standard' || kind === 'glass-ultra' || kind === 'nav-docked' ||
            kind === 'nav-floating' || kind === 'glass-none') ? '#191A1C' : '#F4F5F7')
      )
    }
  }

  @Builder
  previewRow(label: string, thumb: string, group: string, value: string) {
    Row({ space: 12 }) {
      this.miniThumb(thumb)
      Text(label)
        .fontSize(this.theme.scaled(ThemeType.BODY))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.choiceSelected(group, value)) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(20)
          .fontColor([this.theme.colors.primary])
          .accessibilityLevel('no')
      }
    }
    .width('100%')
    .padding({ left: 10, right: 12, top: 11, bottom: 11 })
    .alignItems(VerticalAlign.Center)
    .accessibilitySelected(this.choiceSelected(group, value))
    .onClick(() => {
      this.pickChoice(group, value);
    })
  }

  // ---- sections -----------------------------------------------------------

  @Builder
  themeModeSection() {
    Column() {
      SectionHeader({ title: Strings.t(K.themeMode) })
      Card({ inset: 4 }) {
        Column() {
          this.previewRow(Strings.t(K.auto), 'system', 'mode', 'system')
          this.previewRow(Strings.t(K.light), 'light', 'mode', 'light')
          this.previewRow(Strings.t(K.dark), 'dark', 'mode', 'dark')
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  pureBlackSection() {
    Column() {
      SectionHeader({ title: Strings.t(K.pureBlackMode) })
      Card({ inset: 4 }) {
        Column() {
          this.previewRow(Strings.t(K.standard), 'dark', 'pureBlack', '0')
          this.previewRow(Strings.t(K.pureBlack), 'pureBlack', 'pureBlack', '1')
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  swatchColor(color: string) {
    Button({ type: ButtonType.Circle, stateEffect: true }) {
      Stack({ alignContent: Alignment.Center }) {
        Circle()
          .width(32)
          .height(32)
          .fill(color)
        if (color === this.theme.primaryColor) {
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(18)
            .fontColor([this.checkTint(color)])
            .accessibilityLevel('no')
        }
      }
    }
    .width(44)
    .height(44)
    .padding(0)
    .backgroundColor(Color.Transparent)
    .accessibilityText(color)
    .accessibilitySelected(color === this.theme.primaryColor)
    .borderRadius(22)
    .border({
      width: color === this.theme.primaryColor ? 2.5 : 0,
      color: color === this.theme.primaryColor ? color : '#00000000'
    })
    .margin({ right: 8, bottom: 8 })
    .onClick(() => {
      this.manager().setPrimaryColor(color);
    })
  }

  @Builder
  colorSection() {
    Column() {
      SectionHeader({
        title: Strings.t(K.themeColor),
        action: Strings.t(K.reset),
        onAction: () => {
          this.showReset = true;
        }
      })
      Card() {
        Column() {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(this.theme.primaryColors, (color: string) => {
              this.swatchColor(color)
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

          Row({ space: 8 }) {
            Text(Strings.t(K.colorStyle))
              .fontSize(this.theme.scaled(ThemeType.BODY))
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
              .layoutWeight(1)
            Text(this.styleLabel(this.theme.colorStyle))
              .fontSize(this.theme.scaled(ThemeType.BODY))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
            SymbolGlyph($r('sys.symbol.chevron_forward'))
              .fontSize(16)
              .fontColor([this.theme.colors.onSurfaceVariant])
              .accessibilityLevel('no')
          }
          .width('100%')
          .padding({ left: 4, right: 4, top: 12, bottom: 6 })
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.colorStyleSheet = true;
          })
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  previewChoiceSection(title: string, rows: string[]) {
    Column() {
      SectionHeader({ title: title })
      Card({ inset: 4 }) {
        Column() {
          ForEach(rows, (row: string) => {
            if (row === 'nav-floating') {
              this.previewRow(Strings.t(K.floating), 'nav-floating', 'nav', 'floating')
            } else if (row === 'nav-docked') {
              this.previewRow(Strings.t(K.docked), 'nav-docked', 'nav', 'docked')
            } else if (row === 'tab-slide') {
              this.previewRow(Strings.t(K.slide), 'tab-slide', 'tab', 'slide')
            } else if (row === 'tab-fade') {
              this.previewRow(Strings.t(K.fade), 'tab-fade', 'tab', 'fade')
            } else if (row === 'glass-none') {
              this.previewRow(Strings.t(K.none), 'glass-none', 'glass', 'none')
            } else if (row === 'glass-standard') {
              this.previewRow(Strings.t(K.standard), 'glass-standard', 'glass', 'standard')
            } else if (row === 'glass-ultra') {
              this.previewRow(Strings.t(K.ultra), 'glass-ultra', 'glass', 'ultra')
            }
          }, (row: string) => row)
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  togglesSection() {
    Column() {
      SectionHeader({ title: Strings.t(K.sidebar) })
      Card({ inset: 12 }) {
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
      Card({ inset: 12 }) {
        SwitchRow({
          title: Strings.t(K.filledIcons),
          isOn: this.theme.filledPrefixIcons,
          onToggle: (value: boolean) => {
            this.manager().setFilledPrefixIcons(value);
          }
        })
      }

      SectionHeader({ title: Strings.t(K.fontFamily) })
      Card({ inset: 12 }) {
        Row({ space: 12 }) {
          Text('Aa')
            .fontSize(this.theme.scaled(ThemeType.BODY))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
          TextInput({ text: this.theme.fontFamily, placeholder: Strings.t(K.defaultText) })
            .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .placeholderColor(this.theme.colors.outline)
            .fontFamily(this.theme.fontFamily)
            .backgroundColor('#00000000')
            .padding({ left: 0, right: 0 })
            .height(40)
            .textAlign(TextAlign.End)
            .layoutWeight(1)
            .onChange((value: string) => {
              if (value !== this.theme.fontFamily) {
                this.manager().setFontFamily(value);
              }
            })
        }
        .width('100%')
        .padding({ left: 4, right: 4 })
        .alignItems(VerticalAlign.Center)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  textScaleSection() {
    Column() {
      SectionHeader({ title: Strings.t(K.textScale) })
      Card({ inset: 16 }) {
        Column({ space: 8 }) {
          Row({ space: 12 }) {
            Column({ space: 2 }) {
              Text('Aa')
                .fontSize(this.theme.scaled(ThemeType.TITLE_3))
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .lineHeight(this.theme.scaled(ThemeType.LINE_TITLE_3))
              Text(Strings.t(K.textScalePreview))
                .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .lineHeight(this.theme.scaled(ThemeType.LINE_SUBHEADLINE))
                .maxLines(2)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text(this.scalePercent())
              .fontSize(this.theme.scaled(ThemeType.SUBHEADLINE))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(14)
              .backgroundColor(this.theme.colors.surfaceContainerHigh)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)

          Row({ space: 12 }) {
            Text('A')
              .fontSize(this.theme.scaled(ThemeType.FOOTNOTE))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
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
              .enabled(this.theme.textScaleEnabled)
              .layoutWeight(1)
              .onChange((value: number, mode: SliderChangeMode) => {
                if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                  this.manager().setTextScale(value);
                }
              })
            Text('A')
              .fontSize(this.theme.scaled(ThemeType.TITLE_2))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
        .width('100%')
      }

      Row().width('100%').height(4)
      SegmentedControl({
        options: [Strings.t(K.followSystem), Strings.t(K.custom)],
        values: ['follow', 'custom'],
        selected: this.theme.textScaleEnabled ? 'custom' : 'follow',
        onSelect: (value: string) => {
          this.manager().setTextScaleEnabled(value === 'custom');
        }
      })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  colorStyleRow(value: string) {
    Row({ space: 8 }) {
      Text(this.styleLabel(value))
        .fontSize(this.theme.scaled(ThemeType.BODY))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(ThemeType.LINE_BODY))
        .layoutWeight(1)
      if (value === this.theme.colorStyle) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(20)
          .fontColor([this.theme.colors.primary])
          .accessibilityLevel('no')
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .accessibilitySelected(value === this.theme.colorStyle)
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.manager().setColorStyle(value);
      this.colorStyleSheet = false;
    })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Scroll() {
        Column({ space: 8 }) {
          this.previewCard()

          this.themeModeSection()
          this.pureBlackSection()
          this.colorSection()
          this.previewChoiceSection(Strings.t(K.navigationBarStyle), ['nav-floating', 'nav-docked'])
          this.previewChoiceSection(Strings.t(K.tabAnimation), ['tab-slide', 'tab-fade'])
          this.previewChoiceSection(Strings.t(K.liquidGlass), ['glass-none', 'glass-standard', 'glass-ultra'])
          this.togglesSection()
          this.textScaleSection()

          Row().width('100%').height(24)
        }
        .width('100%')
        .padding({ left: ThemeSpace.PAGE, right: ThemeSpace.PAGE, top: 4, bottom: 24 })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
      .backgroundColor(this.theme.colors.background)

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

      BottomSheet({
        visible: $colorStyleSheet,
        title: Strings.t(K.colorStyle),
        maxHeightRatio: 0.5
      }) {
        Column() {
          ForEach(this.styleValues(), (value: string) => {
            this.colorStyleRow(value)
          }, (value: string) => value)
        }
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
