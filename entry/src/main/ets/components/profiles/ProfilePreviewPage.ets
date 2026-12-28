/**
 * Profile preview / inspect sub-page (F9, F16 — `profile.preview {compose: Recipe}`
 * and `profile.inspect {profile:{path}}`).
 *
 * The preview is built from the same Recipe the apply would send (source policy,
 * script/providers binding, override patch), so what is shown is what apply does.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { ProfileItem } from '../../services/Models';
import {
  ComposeReport,
  OutboundRef,
  ProfileInspect,
  ProfilePreview,
  SectionPreview
} from '../../services/models/ProfileModels';
import { Recipe } from '../../services/Recipe';
import { ProfilesState } from '../../services/state/ProfilesState';
import {
  buildRecipeForProfile,
  errorText,
  inspectProfile,
  previewProfile
} from '../../services/ProfileApi';
import { SectionHeader } from '../common/SectionHeader';
import { ActionButton } from '../common/ActionButton';
import { Card } from '../common/Card';

@Component
export struct ProfilePreviewPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop profileId: string = '';
  @State loading: boolean = true;
  @State error: string = '';
  @State inspect: ProfileInspect | null = null;
  @State preview: ProfilePreview | null = null;
  @State showDocument: boolean = false;
  @State documentText: string = '';
  @State title: string = '';
  private state: ProfilesState = ProfilesState.ensure();

  aboutToAppear(): void {
    this.load();
  }

  private recipe(): Recipe | null {
    const item: ProfileItem | undefined = this.state.find(this.profileId);
    if (item === undefined) {
      return null;
    }
    return buildRecipeForProfile(item, this.state.recipeOptionsFor(item));
  }

  async load(): Promise<void> {
    this.loading = true;
    this.error = '';
    const item: ProfileItem | undefined = this.state.find(this.profileId);
    if (item === undefined) {
      this.loading = false;
      this.error = 'profile not found';
      return;
    }
    this.title = item.name;
    const decryptError: string = await this.state.ensureDecrypted(item);
    if (decryptError !== '') {
      this.loading = false;
      this.error = decryptError;
      return;
    }
    const recipe: Recipe | null = this.recipe();
    if (recipe === null) {
      this.loading = false;
      return;
    }
    try {
      const inspect: ProfileInspect | null = await inspectProfile(item.path);
      this.inspect = inspect;
    } catch (err) {
      this.inspect = null;
      this.error = errorText(err);
    }
    try {
      const preview: ProfilePreview | null = await previewProfile(recipe, this.showDocument);
      this.preview = preview;
      if (preview !== null && this.showDocument) {
        this.documentText = preview.document;
      }
    } catch (err) {
      this.preview = null;
      this.error = errorText(err);
    }
    this.loading = false;
  }

  async toggleDocument(): Promise<void> {
    this.showDocument = !this.showDocument;
    const recipe: Recipe | null = this.recipe();
    if (recipe === null) {
      return;
    }
    this.loading = true;
    try {
      if (this.showDocument) {
        const preview: ProfilePreview | null = await previewProfile(recipe, true);
        if (preview !== null) {
          this.documentText = preview.document;
        }
      }
    } catch (err) {
      this.error = errorText(err);
    }
    this.loading = false;
  }

  private joinedRefs(refs: OutboundRef[], limit: number): string {
    const names: string[] = [];
    let i: number = 0;
    while (i < refs.length && i < limit) {
      names.push(refs[i].name);
      i++;
    }
    let out: string = names.join(', ');
    if (refs.length > limit) {
      out += ' … (+' + (refs.length - limit).toString() + ')';
    }
    return out;
  }

  private sectionValue(section: SectionPreview): string {
    if (section.error !== '') {
      return section.error;
    }
    if (section.value === null) {
      return '';
    }
    try {
      const text: string = JSON.stringify(section.value);
      if (text.length > 600) {
        return text.substring(0, 600) + '…';
      }
      return text;
    } catch (err) {
      return '';
    }
  }

  private report(): ComposeReport {
    if (this.preview !== null) {
      return this.preview.report;
    }
    return new ComposeReport();
  }

  private hasReport(): boolean {
    const r: ComposeReport = this.report();
    return r.inbounds > 0 || r.removed.length > 0 || r.hostEffects.length > 0 || r.unresolved.length > 0;
  }

  @Builder
  labelValue(label: string, value: string) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize(this.theme.scaled(12))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('34%')
      Text(value)
        .fontSize(this.theme.scaled(12))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ top: 3, bottom: 3 })
  }

  build() {
    Scroll() {
      Column({ space: 8 }) {
        if (this.loading) {
          Row({ space: 8 }) {
            LoadingProgress().width(20).height(20).color(this.theme.colors.primary)
            Text(Strings.t(K.preview))
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.onSurfaceVariant)
          }
          .padding({ top: 24 })
        }
        if (this.error !== '') {
          Text(this.error)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.error)
            .width('100%')
            .padding({ left: 4, top: 6, bottom: 6 })
        }
        Row({ space: 10 }) {
          ActionButton({
            label: Strings.t(K.update),
            variant: 'tonal',
            onTap: () => {
              this.load();
            }
          })
          ActionButton({
            label: Strings.t(K.runtimeConfig),
            variant: 'tonal',
            onTap: () => {
              this.toggleDocument();
            }
          })
        }
        .width('100%')

        if (this.preview !== null) {
          SectionHeader({ title: Strings.t(K.preview), inset: 4 })
          Card({ inset: 14, cornerRadius: 16, fill: 'container' }) {
            Column({ space: 2 }) {
              this.labelValue(Strings.t(K.proxies), this.preview.proxies.length.toString())
              this.labelValue(Strings.t(K.proxyGroup), this.preview.proxyGroups.length.toString())
              this.labelValue(Strings.t(K.rules), this.preview.rules.toString())
              if (this.preview.digest !== '') {
                this.labelValue('digest', this.preview.digest.length > 16
                  ? this.preview.digest.substring(0, 16) + '…' : this.preview.digest)
              }
              if (this.preview.matchRules.length > 0) {
                this.labelValue(Strings.t(K.matchedRules), this.preview.matchRules.join(', '))
              }
            }
            .width('100%')
          }
          if (this.preview.proxies.length > 0) {
            SectionHeader({ title: Strings.t(K.proxies), inset: 4 })
            Text(this.joinedRefs(this.preview.proxies, 120))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
          }
          if (this.preview.proxyGroups.length > 0) {
            SectionHeader({ title: Strings.t(K.proxyGroup), inset: 4 })
            Text(this.joinedRefs(this.preview.proxyGroups, 60))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
          }
          if (this.hasReport()) {
            SectionHeader({ title: Strings.t(K.overrideEntries), inset: 4 })
            Card({ inset: 14, cornerRadius: 16, fill: 'container' }) {
              Column({ space: 2 }) {
                if (this.report().inbounds > 0) {
                  this.labelValue(Strings.t(K.inbound), this.report().inbounds.toString())
                }
                if (this.report().removed.length > 0) {
                  this.labelValue(Strings.t(K.filter), this.report().removed.join(', '))
                }
                if (this.report().hostEffects.length > 0) {
                  this.labelValue('host-effects', this.report().hostEffects.join(', '))
                }
                if (this.report().unresolved.length > 0) {
                  this.labelValue('unresolved', this.report().unresolved.join(', '))
                }
              }
              .width('100%')
            }
          }
          if (this.preview.sections.length > 0) {
            SectionHeader({ title: Strings.t(K.profileResources), inset: 4 })
            ForEach(this.preview.sections, (section: SectionPreview) => {
              Column({ space: 2 }) {
                Text(section.name)
                  .fontSize(this.theme.scaled(13))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(section.error !== '' ? this.theme.colors.error : this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                if (this.sectionValue(section) !== '') {
                  Text(this.sectionValue(section))
                    .fontSize(this.theme.scaled(11))
                    .fontColor(this.theme.colors.onSurfaceVariant)
                    .fontFamily(this.theme.fontFamily)
                    .width('100%')
                }
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              .padding({ top: 4, bottom: 4 })
            }, (section: SectionPreview) => section.name + '|' + section.error + '|' + this.sectionValue(section).length.toString())
          }
          if (this.showDocument && this.documentText !== '') {
            SectionHeader({ title: Strings.t(K.runtimeConfig), inset: 4 })
            Text(this.documentText.length > 20000
              ? this.documentText.substring(0, 20000) + '\n…'
              : this.documentText)
              .fontSize(this.theme.scaled(11))
              .fontFamily(this.theme.fontFamily)
              .fontColor(this.theme.colors.onSurfaceVariant)
              .width('100%')
          }
        }
        if (this.inspect !== null) {
          SectionHeader({ title: 'profile.inspect', inset: 4 })
          Card({ inset: 14, cornerRadius: 16, fill: 'container' }) {
            Column({ space: 2 }) {
              this.labelValue(Strings.t(K.proxies), this.inspect.proxies.toString())
              this.labelValue(Strings.t(K.proxyGroup), this.inspect.proxyGroups.toString())
              this.labelValue(Strings.t(K.rules), this.inspect.rules.toString())
              if (this.inspect.digest !== '') {
                this.labelValue('digest', this.inspect.digest.length > 16
                  ? this.inspect.digest.substring(0, 16) + '…' : this.inspect.digest)
              }
              if (this.inspect.matchRules.length > 0) {
                this.labelValue(Strings.t(K.matchedRules), this.inspect.matchRules.join(', '))
              }
            }
            .width('100%')
          }
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 32 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
    .align(Alignment.Top)
  }
}
