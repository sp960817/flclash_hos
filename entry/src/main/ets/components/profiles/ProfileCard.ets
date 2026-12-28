/**
 * Profile card (FlClash v0.9.7 profiles list item): label + selection badge,
 * type / last update line, subscription usage bar + expiry (url profiles),
 * and the per-profile actions (update / edit / more).
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { Card } from '../common/Card';
import { Glyph } from '../common/Glyph';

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
      .fontColor(enabled ? this.theme.colors.primary : this.theme.colors.outline)
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .borderRadius(14)
      .backgroundColor(this.theme.colors.surfaceContainer)
      .onClick(() => {
        if (enabled) {
          onTap();
        }
      })
  }

  build() {
    Card({ inset: 14, cornerRadius: 18 }) {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(this.model.label)
              .fontSize(this.theme.scaled(16))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.typeLabel() + (this.model.agoText !== '' ? ' · ' + this.model.agoText : ''))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if (this.model.updating) {
            LoadingProgress()
              .width(20)
              .height(20)
              .color(this.theme.colors.primary)
          }
          if (this.model.selected) {
            Row() {
              Glyph({ icon: $r('app.media.ic_check'), iconSize: 16, tint: this.theme.colors.onPrimary })
            }
            .width(24)
            .height(24)
            .borderRadius(12)
            .justifyContent(FlexAlign.Center)
            .backgroundColor(this.theme.colors.primary)
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.model.hasUserinfo) {
          Column({ space: 4 }) {
            if (this.model.usageRatio >= 0) {
              Stack({ alignContent: Alignment.Start }) {
                Row()
                  .width('100%')
                  .height(5)
                  .borderRadius(3)
                  .backgroundColor(this.theme.colors.outlineVariant)
                Row()
                  .width((this.model.usageRatio * 100).toFixed(1) + '%')
                  .height(5)
                  .borderRadius(3)
                  .backgroundColor(this.barColor())
              }
              .width('100%')
              .height(5)
            }
            Row({ space: 8 }) {
              Text(this.model.usedText + (this.model.totalText !== '' ? ' / ' + this.model.totalText : ''))
                .fontSize(this.theme.scaled(11))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.model.expireText !== '') {
                Text(this.model.expireText)
                  .fontSize(this.theme.scaled(11))
                  .fontColor(this.model.expireSoon ? this.theme.colors.error : this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .maxLines(1)
              }
            }
            .width('100%')
          }
          .width('100%')
        }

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
          this.chip(Strings.t(K.more), true, () => {
            this.onMore();
          })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .onClick(() => {
        if (!this.model.selected && !this.model.updating) {
          this.onApply();
        }
      })
    }
  }
}
