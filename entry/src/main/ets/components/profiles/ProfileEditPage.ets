/**
 * Edit profile sub-page (FlClash v0.9.7 `views/profiles/edit.dart`):
 * grouped section cards for label / URL / age secret key, auto-update switch
 * + interval (minutes), trustInbounds with footer, custom profile entry,
 * links to Preview / Extend, Save and Delete.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { ProfileItem } from '../../services/Models';
import { ProfileMeta } from '../../services/models/ProfileModels';
import { ProfilesState } from '../../services/state/ProfilesState';
import { FormRow } from '../common/FormRow';
import { SwitchRow } from '../common/SwitchRow';
import { SectionHeader } from '../common/SectionHeader';
import { ActionButton } from '../common/ActionButton';
import { ListRow } from '../common/ListRow';
import { AppDialog } from '../common/Dialog';
import { Card } from '../common/Card';
import { ProfileNav } from './RouteHost';
import { PROFILE_CARD_RADIUS, PROFILE_SECTION_GAP } from './ProfileTheme';

@Component
export struct ProfileEditPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop profileId: string = '';
  @State labelInput: string = '';
  @State urlInput: string = '';
  @State ageKeyInput: string = '';
  @State autoUpdate: boolean = true;
  @State intervalInput: string = '1440';
  @State trustInbounds: boolean = false;
  @State isUrl: boolean = false;
  @State isCustom: boolean = false;
  @State message: string = '';
  @State confirmDelete: boolean = false;
  @State loaded: boolean = false;
  private state: ProfilesState = ProfilesState.ensure();

  aboutToAppear(): void {
    this.load();
  }

  private load(): void {
    const item: ProfileItem | undefined = this.state.find(this.profileId);
    if (item === undefined) {
      this.message = 'profile not found';
      return;
    }
    const meta: ProfileMeta = this.state.metaOf(this.profileId);
    this.labelInput = item.name;
    this.urlInput = item.url !== undefined ? item.url : '';
    this.ageKeyInput = meta.ageSecretKey;
    this.autoUpdate = meta.autoUpdate;
    this.intervalInput = meta.autoUpdateIntervalMinutes.toString();
    this.trustInbounds = meta.trustInbounds;
    this.isUrl = item.type === 'url';
    this.isCustom = item.type === 'custom';
    this.loaded = true;
  }

  private save(): void {
    const label: string = this.labelInput.trim();
    if (label === '') {
      this.message = Strings.t(K.profileNameNullValidationDesc);
      return;
    }
    if (this.isUrl && this.urlInput.trim() === '') {
      this.message = Strings.t(K.profileUrlNullValidationDesc);
      return;
    }
    const minutes: number = Number(this.intervalInput.trim());
    if (this.autoUpdate && (!isFinite(minutes) || minutes <= 0)) {
      this.message = Strings.t(K.profileAutoUpdateIntervalInvalidValidationDesc);
      return;
    }
    this.state.renameProfile(this.profileId, label);
    if (this.isUrl) {
      this.state.setUrl(this.profileId, this.urlInput);
    }
    this.state.setAutoUpdate(this.profileId, this.autoUpdate, this.autoUpdate ? minutes : -1);
    if (this.isUrl) {
      this.state.setTrustInbounds(this.profileId, this.trustInbounds);
    }
    this.state.setAgeSecretKey(this.profileId, this.ageKeyInput);
    this.state.reapplyIfSelected(this.profileId).catch(() => {
      // apply errors land in AppStore.lastApplyError
    });
    this.message = '';
    if (!ProfileNav.open('', '')) {
      this.message = Strings.t(K.save);
    }
  }

  @Builder
  divider() {
    Divider()
      .color(this.theme.colors.outlineVariant)
      .strokeWidth(0.5)
      .opacity(0.6)
      .margin({ left: 12, right: 12 })
  }

  @Builder
  confirmDialog() {
    AppDialog({
      show: $confirmDelete,
      title: Strings.t(K.tip),
      message: Strings.t(K.deleteTip, [Strings.t(K.profile)]),
      confirmText: Strings.t(K.delete),
      cancelText: Strings.t(K.cancel),
      destructive: true,
      onConfirm: () => {
        this.state.removeProfile(this.profileId);
        if (!ProfileNav.open('', '')) {
          this.loaded = false;
        }
      }
    })
  }

  build() {
    Stack() {
      Scroll() {
        Column({ space: PROFILE_SECTION_GAP }) {
          if (this.message !== '') {
            Text(this.message)
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .borderRadius(14)
              .backgroundColor(this.theme.colors.surfaceContainer)
          }

          Column() {
            SectionHeader({ title: Strings.t(K.profile), inset: 4 })
            Card({ inset: 6, cornerRadius: PROFILE_CARD_RADIUS }) {
              Column() {
                FormRow({
                  label: Strings.t(K.nameKey),
                  text: this.labelInput,
                  placeholder: Strings.t(K.required),
                  onTextChange: (value: string) => {
                    this.labelInput = value;
                  }
                })
                if (this.isUrl) {
                  this.divider()
                  FormRow({
                    label: Strings.t(K.url),
                    text: this.urlInput,
                    placeholder: 'https://…',
                    onTextChange: (value: string) => {
                      this.urlInput = value;
                    }
                  })
                }
                this.divider()
                FormRow({
                  label: Strings.t(K.ageSecretKey),
                  text: this.ageKeyInput,
                  placeholder: Strings.t(K.optional),
                  hint: Strings.t(K.ageEncryptedProfile) + ' — ' + Strings.t(K.ageSecretKeyRequiredTip),
                  onTextChange: (value: string) => {
                    this.ageKeyInput = value;
                  }
                })
              }
              .width('100%')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          if (this.isUrl) {
            Card({ inset: 6, cornerRadius: PROFILE_CARD_RADIUS }) {
              Column() {
                SwitchRow({
                  title: Strings.t(K.autoUpdate),
                  isOn: this.autoUpdate,
                  onToggle: (value: boolean) => {
                    this.autoUpdate = value;
                  }
                })
                if (this.autoUpdate) {
                  this.divider()
                  FormRow({
                    label: Strings.t(K.autoUpdateInterval),
                    text: this.intervalInput,
                    placeholder: '1440',
                    numeric: true,
                    hint: Strings.t(K.minutes),
                    onTextChange: (value: string) => {
                      this.intervalInput = value;
                    }
                  })
                }
              }
              .width('100%')
            }
            .width('100%')

            Column() {
              Card({ inset: 6, cornerRadius: PROFILE_CARD_RADIUS }) {
                SwitchRow({
                  title: Strings.t(K.trustSubscription),
                  isOn: this.trustInbounds,
                  onToggle: (value: boolean) => {
                    this.trustInbounds = value;
                  }
                })
              }
              .width('100%')
              Text(Strings.t(K.trustSubscriptionDesc))
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .width('100%')
                .padding({ left: 12, right: 12, top: 8 })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (this.isCustom) {
            Card({ inset: 4, cornerRadius: PROFILE_CARD_RADIUS }) {
              ListRow({
                title: Strings.t(K.customProfile),
                subtitle: Strings.t(K.edit),
                icon: $r('app.media.ic_edit'),
                onTap: () => {
                  ProfileNav.open('custom_profile', this.profileId);
                }
              })
            }
            .width('100%')
          }

          Column({ space: 10 }) {
            Row({ space: 10 }) {
              ActionButton({
                label: Strings.t(K.preview),
                variant: 'tonal',
                isEnabled: this.loaded,
                onTap: () => {
                  ProfileNav.open('profile_preview', this.profileId);
                }
              })
              ActionButton({
                label: Strings.t(K.extend),
                variant: 'tonal',
                isEnabled: this.loaded,
                onTap: () => {
                  ProfileNav.open('profile_override', this.profileId);
                }
              })
            }
            .width('100%')
            Row({ space: 10 }) {
              ActionButton({
                label: Strings.t(K.save),
                variant: 'filled',
                isEnabled: this.loaded,
                onTap: () => {
                  this.save();
                }
              })
            }
            .width('100%')
            .justifyContent(FlexAlign.End)
          }
          .width('100%')
          .margin({ top: 2 })

          Card({ inset: 4, cornerRadius: PROFILE_CARD_RADIUS }) {
            ListRow({
              title: Strings.t(K.delete),
              subtitle: Strings.t(K.deleteTip, [Strings.t(K.profile)]),
              icon: $r('app.media.ic_delete'),
              destructive: true,
              showChevron: false,
              onTap: () => {
                this.confirmDelete = true;
              }
            })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 32 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .align(Alignment.Top)

      this.confirmDialog()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
