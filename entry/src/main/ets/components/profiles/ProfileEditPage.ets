/**
 * Edit profile sub-page (FlClash v0.9.7 `views/profiles/edit.dart`):
 * label / URL / auto-update switch + interval (minutes) / trustInbounds, plus
 * links to Preview / Extend and Delete.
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
import { ProfileNav } from './RouteHost';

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
        Column({ space: 6 }) {
          SectionHeader({ title: Strings.t(K.profile), inset: 4 })
          FormRow({
            label: Strings.t(K.label),
            text: this.labelInput,
            placeholder: Strings.t(K.label),
            onTextChange: (value: string) => {
              this.labelInput = value;
            }
          })
          if (this.isUrl) {
            FormRow({
              label: Strings.t(K.url),
              text: this.urlInput,
              placeholder: 'https://…',
              onTextChange: (value: string) => {
                this.urlInput = value;
              }
            })
          }
          FormRow({
            label: Strings.t(K.ageSecretKey),
            text: this.ageKeyInput,
            placeholder: 'AGE-SECRET-KEY-1…',
            hint: Strings.t(K.ageEncryptedProfile) + ' — ' + Strings.t(K.ageSecretKeyRequiredTip),
            onTextChange: (value: string) => {
              this.ageKeyInput = value;
            }
          })
          if (this.isUrl) {
            SwitchRow({
              title: Strings.t(K.autoUpdate),
              subtitle: Strings.t(K.autoUpdateInterval) + ' (' + Strings.t(K.minutes) + ')',
              isOn: this.autoUpdate,
              onToggle: (value: boolean) => {
                this.autoUpdate = value;
              }
            })
            if (this.autoUpdate) {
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
            SwitchRow({
              title: Strings.t(K.trustSubscription),
              subtitle: Strings.t(K.trustSubscriptionDesc),
              isOn: this.trustInbounds,
              onToggle: (value: boolean) => {
                this.trustInbounds = value;
              }
            })
          }
          if (this.isCustom) {
            ListRow({
              title: Strings.t(K.customProfile),
              subtitle: Strings.t(K.edit),
              icon: $r('app.media.ic_edit'),
              onTap: () => {
                ProfileNav.open('custom_profile', this.profileId);
              }
            })
          }
          if (this.message !== '') {
            Text(this.message)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.error)
              .width('100%')
              .padding({ left: 4, top: 4 })
          }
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
            Blank()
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
          .margin({ top: 12 })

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
          .margin({ top: 8 })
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
