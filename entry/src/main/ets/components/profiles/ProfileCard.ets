/**
 * Profile card (FlClash v0.9.7 profiles list item):
 * a tonal card with headline label + expiry chip, footnote subtitle
 * (usage / total for url profiles, otherwise Remote / Local / Custom),
 * trailing last-update time + selection badge, optional usage bar, and the
 * per-profile actions (apply / update / edit / more).
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { Glyph } from '../common/Glyph';
import { PROFILE_CARD_RADIUS } from './ProfileTheme';

/** Snapshot of everything a card renders (rebuilt by ProfilesView on every store change). */
export class ProfileCardModel {
  id: string = '';
  label: string = '';
  /** 'url' | 'file' | 'inline' | 'custom' */
  type: string = '';
  url: string = '';
  selected: boolean = false;
  updating: boolean = false;
  updatedAt: number = 0;
  agoText: string = '';
  /** '' = no subscription info */
  subtitle: string = '';
  hasUserinfo: boolean = false;
  usedText: string = '';
  totalText: string = '';
  /** 0..1, -1 = no total */
  usageRatio: number = -1;
  expireText: string = '';
  expireSoon: boolean = false;
  autoUpdate: boolean = true;
  trustInbounds: boolean = false;

  /** ForEach key: changes whenever anything visible changes. */
  key(): string {
    return [this.id, this.label, this.type, this.selected ? '1' : '0', this.updating ? '1' : '0',
      this.updatedAt.toString(), this.agoText, this.usedText, this.totalText, this.expireText,
      this.usageRatio >= 0 ? this.usageRatio.toFixed(3) : 'n', this.autoUpdate ? '1' : '0'].join('|');
  }
}

@Component
export struct ProfileCard {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop model: ProfileCardModel = new ProfileCardModel();
  onApply: () => void = () => {
  };
  onUpdate: () => void = () => {
  };
  onEdit: () => void = () => {
  };
  onMore: () => void = () => {
  };

  private isUrl(): boolean {
    return this.model.type === 'url';
  }

  private typeLabel(): string {
    if (this.model.type === 'url') {
      return Strings.t(K.remote);
    }
    if (this.model.type === 'custom') {
      return Strings.t(K.customProfile);
    }
    return Strings.t(K.local);
  }

  private subtitleText(): string {
    if (this.model.hasUserinfo) {
      return this.model.usedText + (this.model.totalText !== '' ? ' / ' + this.model.totalText : '');
    }
    return this.typeLabel();
  }

  private expireColor(): string {
    return this.model.expireSoon ? this.theme.colors.error : this.theme.colors.primary;
  }

  /** 15% alpha tint of a '#RRGGBB' theme color (official ExpireChip opacity15). */
  private tint15(hex: string): string {
    if (hex.length === 7 && hex.charAt(0) === '#') {
      return '#26' + hex.substring(1);
    }
    return hex;
  }

  private titleColor(): string {
    return this.model.selected ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurface;
  }

  private subtitleColor(): string {
    return this.model.selected ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurfaceVariant;
  }

  private barColor(): string {
    if (this.model.usageRatio >= 0.9) {
      return this.theme.colors.error;
    }
    if (this.model.usageRatio >= 0.7) {
      return this.theme.colors.warning;
    }
    return this.theme.colors.primary;
  }

  @Builder
  chip(label: string, enabled: boolean, onTap: () => void) {
    Text(label)
      .fontSize(this.theme.scaled(12))
      .fontWeight(FontWeight.Medium)
      .fontColor(enabled ? (this.model.selected ? this.theme.colors.onPrimaryContainer : this.theme.colors.primary)
        : this.theme.colors.outline)
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
      .borderRadius(16)
      .backgroundColor(enabled ? (this.model.selected ? '#26000000' : this.theme.colors.primaryContainer)
        : (this.model.selected ? '#1F000000' : this.theme.colors.surfaceContainer))
      .opacity(enabled ? 1 : 0.7)
      .onClick(() => {
        if (enabled) {
          onTap();
        }
      })
  }

  @Builder
  selectionBadge() {
    Row() {
      Glyph({ icon: $r('app.media.ic_check'), iconSize: 15, tint: this.theme.colors.onPrimary })
    }
    .width(24)
    .height(24)
    .borderRadius(12)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.theme.colors.primary)
  }

  @Builder
  expireChip() {
    Text(this.model.expireText)
      .fontSize(this.theme.scaled(12))
      .fontWeight(FontWeight.Medium)
      .fontColor(this.expireColor())
      .fontFamily(this.theme.fontFamily)
      .maxLines(1)
      .padding({ left: 8, right: 8, top: 2, bottom: 2 })
      .borderRadius(999)
      .backgroundColor(this.tint15(this.expireColor()))
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        Column({ space: 3 }) {
          Row({ space: 6 }) {
            Text(this.model.label)
              .fontSize(this.theme.scaled(16))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.titleColor())
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (this.model.hasUserinfo && this.model.expireText !== '') {
              this.expireChip()
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(this.subtitleText())
            .fontSize(this.theme.scaled(12))
            .fontColor(this.subtitleColor())
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')

          if (this.model.hasUserinfo && this.model.usageRatio >= 0) {
            Stack({ alignContent: Alignment.Start }) {
              Row()
                .width('100%')
                .height(4)
                .borderRadius(2)
                .backgroundColor(this.model.selected ? '#33000000' : this.theme.colors.outlineVariant)
              Row()
                .width((this.model.usageRatio * 100).toFixed(1) + '%')
                .height(4)
                .borderRadius(2)
                .backgroundColor(this.barColor())
            }
            .width('100%')
            .height(4)
            .margin({ top: 5 })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Row({ space: 8 }) {
          if (this.model.updating) {
            LoadingProgress()
              .width(22)
              .height(22)
              .color(this.theme.colors.primary)
          } else if (this.model.agoText !== '') {
            Text(this.model.agoText)
              .fontSize(this.theme.scaled(11))
              .fontColor(this.model.selected ? this.theme.colors.onPrimaryContainer : this.theme.colors.outline)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
          }
          if (this.model.selected) {
            this.selectionBadge()
          }
        }
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      Row({ space: 8 }) {
        if (!this.model.selected) {
          this.chip(Strings.t(K.applyNow), true, () => {
            this.onApply();
          })
        }
        if (this.isUrl()) {
          this.chip(Strings.t(K.update), !this.model.updating, () => {
            this.onUpdate();
          })
        }
        Blank()
        this.chip(Strings.t(K.edit), true, () => {
          this.onEdit();
        })
        Text(Strings.t(K.more))
          .fontSize(this.theme.scaled(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.model.selected ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .borderRadius(16)
          .backgroundColor(this.model.selected ? '#26000000' : this.theme.colors.surfaceContainer)
          .onClick(() => {
            this.onMore();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .borderRadius(PROFILE_CARD_RADIUS)
    .backgroundColor(this.model.selected ? this.theme.colors.primaryContainer : this.theme.colors.surface)
    .border({
      width: this.model.selected ? 1.5 : 1,
      color: this.model.selected ? this.theme.colors.primary : this.theme.colors.outlineVariant
    })
    .onClick(() => {
      if (!this.model.selected && !this.model.updating) {
        this.onApply();
      }
    })
  }
}
