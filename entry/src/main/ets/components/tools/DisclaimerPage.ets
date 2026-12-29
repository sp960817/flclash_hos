/**
 * Disclaimer page (FlClash `views/disclaimer.dart`).
 *
 * Two uses:
 *  1. Sub-page route 'disclaimer' — reads the 10 terms; if the current
 *     DISCLAIMER_VERSION is not accepted yet, shows the Agree bar with the
 *     restatement dialog (type the no-service statement to confirm).
 *  2. First-run gate — integration renders
 *     `DisclaimerPage({ requireConsent: true, onExit: ..., onAccepted: ... })`
 *     while `DisclaimerStore.needsConsent()` is true. Exit = decline, Agree =
 *     acceptedDisclaimerVersion pref set to DISCLAIMER_VERSION.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { DisclaimerStore } from '../../services/DisclaimerStore';
import { DISCLAIMER_VERSION } from '../../services/models/ToolsModels';
import { Card } from '../common/Card';
import { ActionButton } from '../common/ActionButton';
import { Glyph } from '../common/Glyph';

class DisclaimerTerm {
  title: string = '';
  content: string = '';

  constructor(title: string, content: string) {
    this.title = title;
    this.content = content;
  }
}

function buildTerms(): DisclaimerTerm[] {
  return [
    new DisclaimerTerm(Strings.t(K.disclaimerSoftwareTitle),
      Strings.t(K.disclaimerSoftwareContent) + '\n\n' + Strings.t(K.disclaimerNoServiceStatement)),
    new DisclaimerTerm(Strings.t(K.disclaimerUsageTitle), Strings.t(K.disclaimerUsageContent)),
    new DisclaimerTerm(Strings.t(K.disclaimerResponsibilityTitle), Strings.t(K.disclaimerResponsibilityContent)),
    new DisclaimerTerm(Strings.t(K.disclaimerThirdPartyTitle), Strings.t(K.disclaimerThirdPartyContent)),
    new DisclaimerTerm(Strings.t(K.disclaimerWarrantyTitle), Strings.t(K.disclaimerWarrantyContent)),
    new DisclaimerTerm(Strings.t(K.disclaimerLiabilityTitle), Strings.t(K.disclaimerLiabilityContent)),
    new DisclaimerTerm(Strings.t(K.disclaimerPrivacyTitle), Strings.t(K.disclaimerPrivacyContent)),
    new DisclaimerTerm(Strings.t(K.disclaimerLicenseTitle), Strings.t(K.disclaimerLicenseContent)),
    new DisclaimerTerm(Strings.t(K.disclaimerChangesTitle), Strings.t(K.disclaimerChangesContent)),
    new DisclaimerTerm(Strings.t(K.disclaimerAcceptTitle), Strings.t(K.disclaimerAcceptContent))
  ];
}

@Component
export struct DisclaimerPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  /** True when used as the blocking first-run gate. */
  requireConsent: boolean = false;
  /** Called when the user declines as the first-run gate. */
  onExit: () => void = () => {
  };
  /** Called after the user agrees and the acceptance pref is stored. */
  onAccepted: () => void = () => {
  };
  @State accepted: boolean = false;
  @State showRestate: boolean = false;
  @State restateText: string = '';

  aboutToAppear(): void {
    this.accepted = DisclaimerStore.isAccepted();
  }

  private statement(): string {
    return Strings.t(K.disclaimerNoServiceStatement);
  }

  private restateMatches(): boolean {
    return this.restateText.trim() === this.statement().trim();
  }

  private restateDiverged(): boolean {
    const text: string = this.restateText.trim();
    if (text === '') {
      return false;
    }
    return !this.restateMatches() && !this.statement().startsWith(text);
  }

  private confirmAgree(): void {
    if (!this.restateMatches()) {
      return;
    }
    DisclaimerStore.accept();
    this.accepted = true;
    this.showRestate = false;
    this.restateText = '';
    this.onAccepted();
  }

  @Builder
  paragraphs(text: string) {
    Column({ space: 10 }) {
      ForEach(text.split('\n\n'), (paragraph: string) => {
        Text(paragraph)
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(23))
          .width('100%')
      }, (paragraph: string, index: number) => index.toString() + ':' + paragraph.length.toString())
    }
    .width('100%')
  }

  @Builder
  consentBar() {
    // Each button sits in a weighted half: ActionButton `stretch` is
    // width('100%') (fine in a Column) and would push the sibling off-screen
    // in a Row, so the wrapper Rows share the width via layoutWeight instead.
    Row({ space: 12 }) {
      if (this.requireConsent) {
        Row() {
          ActionButton({
            label: Strings.t(K.exit),
            variant: 'outlined',
            onTap: () => {
              this.onExit();
            }
          })
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      }
      Row() {
        ActionButton({
          label: Strings.t(K.agree),
          variant: 'filled',
          isEnabled: !this.accepted,
          onTap: () => {
            this.showRestate = true;
          }
        })
      }
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 14 })
    .backgroundColor(this.theme.colors.background)
    .border({ width: { top: 0.5 }, color: this.theme.colors.outlineVariant })
  }

  @Builder
  restateDialog() {
    if (this.showRestate) {
      Column() {
        Column({ space: 12 }) {
          Text(Strings.t(K.disclaimerRestateTitle))
            .fontSize(this.theme.scaled(19))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
          Text(Strings.t(K.disclaimerRestateTip))
            .fontSize(this.theme.scaled(14))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
          Scroll() {
            Text(this.statement())
              .fontSize(this.theme.scaled(14))
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .lineHeight(this.theme.scaled(23))
              .width('100%')
          }
          .width('100%')
          .constraintSize({ maxHeight: 120 })
          .padding(14)
          .borderRadius(14)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .scrollBar(BarState.Auto)

          TextArea({
            text: this.restateText,
            placeholder: Strings.t(K.disclaimerRestateHint)
          })
            .fontSize(this.theme.scaled(14))
            .fontColor(this.theme.colors.onSurface)
            .placeholderColor(this.theme.colors.outline)
            .backgroundColor(this.theme.colors.surfaceContainer)
            .borderRadius(14)
            .height(100)
            .onChange((value: string) => {
              this.restateText = value;
            })
          if (this.restateDiverged()) {
            Text(Strings.t(K.disclaimerRestateMismatch))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
          }
          Row({ space: 4 }) {
            Blank()
            ActionButton({
              label: Strings.t(K.cancel),
              variant: 'text',
              onTap: () => {
                this.showRestate = false;
              }
            })
            ActionButton({
              label: Strings.t(K.confirm),
              variant: 'filled',
              isEnabled: this.restateMatches(),
              onTap: () => {
                this.confirmAgree();
              }
            })
          }
          .width('100%')
          .margin({ top: 2 })
        }
        .width('88%')
        .constraintSize({ maxWidth: 420 })
        .padding(22)
        .borderRadius(26)
        .backgroundColor(this.theme.colors.surfaceContainerHigh)
        .shadow({ radius: 28, color: '#40000000', offsetY: 6 })
        .onClick(() => {
          // swallow scrim clicks
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor(this.theme.colors.scrim)
      .onClick(() => {
        this.showRestate = false;
      })
    }
  }

  build() {
    Stack() {
      Column() {
        Scroll() {
          Row() {
            Column() {
              if (this.requireConsent) {
                Text(Strings.t(K.disclaimer))
                  .fontSize(this.theme.scaled(22))
                  .fontWeight(FontWeight.Bold)
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .width('100%')
                  .padding({ top: 16, bottom: 10 })
              }
              // intro card
              Card({ inset: 20, cornerRadius: 24 }) {
                Row({ space: 16 }) {
                  Glyph({ icon: $r('app.media.ic_tools_disclaimer'), iconSize: 28, tint: this.theme.colors.primary })
                  Text(Strings.t(K.disclaimerDesc))
                    .fontSize(this.theme.scaled(14))
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .fontFamily(this.theme.fontFamily)
                    .lineHeight(this.theme.scaled(23))
                    .layoutWeight(1)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              }

              ForEach(buildTerms(), (term: DisclaimerTerm, index: number) => {
                Column({ space: 12 }) {
                  Row({ space: 12 }) {
                    Text((index + 1).toString())
                      .fontSize(this.theme.scaled(12))
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.theme.colors.onSurfaceVariant)
                      .fontFamily(this.theme.fontFamily)
                      .textAlign(TextAlign.Center)
                      .width(28)
                      .height(28)
                      .borderRadius(14)
                      .backgroundColor(this.theme.colors.surface)
                    Text(term.title)
                      .fontSize(this.theme.scaled(16))
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.theme.colors.onSurface)
                      .fontFamily(this.theme.fontFamily)
                      .layoutWeight(1)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  this.paragraphs(term.content)
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                .margin({ top: 24 })
              }, (term: DisclaimerTerm, index: number) => index.toString() + ':' + term.title)

              if (this.accepted) {
                Row({ space: 8 }) {
                  SymbolGlyph($r('sys.symbol.checkmark')).fontSize(16).fontColor([this.theme.colors.success])
                  Text(Strings.t(K.agree) + ' (v' + DISCLAIMER_VERSION.toString() + ')')
                    .fontSize(this.theme.scaled(13))
                    .fontColor(this.theme.colors.success)
                    .fontFamily(this.theme.fontFamily)
                }
                .width('100%')
                .padding({ top: 20 })
                .alignItems(VerticalAlign.Center)
              }
            }
            .width('100%')
            .constraintSize({ maxWidth: 720 })
            .padding({ left: 16, right: 16, top: 8, bottom: 28 })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
        .enableScrollInteraction(true)

        // FlClash: only the requireConsent layout renders the Agree bar; the
        // normal view is a read-only terms page.
        if (this.requireConsent && !this.accepted) {
          this.consentBar()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.theme.colors.background)

      this.restateDialog()
    }
    .width('100%')
    .height('100%')
  }
}
