import { RuleDef } from '../../services/models/EditorModels';
import { RuleFormSession } from '../../services/state/EditorState';
/**
 * Per-profile Extend page (`profile_override`, FlClash v0.9.7 `ExtendView`):
 * bound script, provider cache, trustInbounds, the override patch currently
 * contributed by WS2's OverrideState (via RecipeHooks), the resulting Recipe
 * and "Apply now" (config.apply source.compose).
 */
import { common } from '@kit.AbilityKit';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { ProfileItem } from '../../services/Models';
import { ProfileMeta, ScriptEntry } from '../../services/models/ProfileModels';
import { PatchEntry, Recipe, RecipeHooks } from '../../services/Recipe';
import { ProfilesState } from '../../services/state/ProfilesState';
import {
  PickedFile,
  RecipeOptions,
  buildRecipeForProfile,
  fileNameOf,
  pickAnyTextFile,
  saveAuxFile
} from '../../services/ProfileApi';
import { SectionHeader } from '../common/SectionHeader';
import { SwitchRow } from '../common/SwitchRow';
import { ActionButton } from '../common/ActionButton';
import { Card } from '../common/Card';
import { ProfileNav } from './RouteHost';
import { PROFILE_CARD_RADIUS } from './ProfileTheme';

/** Last applied recipe/inputs signature per profile (session-local; mirrors ExtendView._applied). */
const appliedSignatures: Map<string, string> = new Map<string, string>();

@Component
export struct ProfileExtendPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop profileId: string = '';
  @State label: string = '';
  @State isUrl: boolean = false;
  @State trustInbounds: boolean = false;
  @State useGlobal: boolean = true;
  @State scriptPath: string = '';
  @State scriptId: string = '';
  @State scripts: ScriptEntry[] = [];
  @State providersPath: string = '';
  @State overrideCount: number = -1;
  @State patchJson: string = '';
  @State recipeJson: string = '';
  @State status: string = '';
  @State busy: boolean = false;
  @State hasChanges: boolean = false;
  private state: ProfilesState = ProfilesState.ensure();

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    const item: ProfileItem | undefined = this.state.find(this.profileId);
    if (item === undefined) {
      this.status = 'profile not found';
      return;
    }
    const meta: ProfileMeta = this.state.metaOf(this.profileId);
    this.label = item.name;
    this.isUrl = item.type === 'url';
    this.useGlobal = meta.useGlobalRules;
    this.trustInbounds = meta.trustInbounds;
    this.scriptPath = meta.scriptPath;
    this.scriptId = meta.scriptId;
    this.scripts = this.state.scripts.slice();
    this.refreshRecipe();
  }

  private boundScriptLabel(): string {
    if (this.scriptId !== '') {
      for (let i = 0; i < this.scripts.length; i++) {
        if (this.scripts[i].id === this.scriptId) {
          return this.scripts[i].name;
        }
      }
      return Strings.t(K.none);
    }
    return this.scriptPath !== '' ? fileNameOf(this.scriptPath) : Strings.t(K.none);
  }

  private chooseScript(id: string): void {
    if (id === '') {
      this.state.setScriptId(this.profileId, '');
      this.state.setScriptPath(this.profileId, '');
    } else {
      this.state.setScriptId(this.profileId, id);
    }
    this.refreshRecipe();
  }

  private refreshRecipe(): void {
    const item: ProfileItem | undefined = this.state.find(this.profileId);
    if (item === undefined) {
      return;
    }
    if (RecipeHooks.hasOverrideProvider()) {
      const patch: PatchEntry[] = RecipeHooks.overridePatchOf(this.profileId);
      this.overrideCount = patch.length;
      const entries: Object[] = [];
      for (const entry of patch) {
        entries.push(entry.toJson());
      }
      this.patchJson = JSON.stringify(entries, null, 1);
      if (this.patchJson.length > 2000) {
        this.patchJson = this.patchJson.substring(0, 2000) + '\n…';
      }
    } else {
      this.overrideCount = -1;
      this.patchJson = '';
    }
    const options: RecipeOptions = this.state.recipeOptionsFor(item);
    this.providersPath = options.providersPath;
    const recipe: Recipe = buildRecipeForProfile(item, options);
    let text: string = JSON.stringify(recipe.toJson(), null, 1);
    if (text.length > 2000) {
      text = text.substring(0, 2000) + '\n…';
    }
    this.recipeJson = text;
    const sig: string = this.signature();
    if (!appliedSignatures.has(this.profileId)) {
      appliedSignatures.set(this.profileId, sig);
    }
    this.hasChanges = appliedSignatures.get(this.profileId) !== sig;
  }

  /** Fingerprint of the inputs ExtendView compares against the applied snapshot. */
  private signature(): string {
    return [this.useGlobal ? JSON.stringify(this.state.globalRules) : 'off', this.scriptId, this.scriptPath, this.trustInbounds ? '1' : '0',
      this.overrideCount.toString(), this.patchJson, this.recipeJson].join('|');
  }

  private hostContext(): common.Context | undefined {
    return this.getUIContext().getHostContext();
  }

  private async pickScript(): Promise<void> {
    const ctx: common.Context | undefined = this.hostContext();
    if (ctx === undefined) {
      return;
    }
    const picked: PickedFile | null = await pickAnyTextFile(ctx, ['Scripts|.js,.ts,.mjs']);
    if (picked === null) {
      return;
    }
    const path: string = saveAuxFile(this.state.filesDir, 'scripts', picked.name, picked.content);
    if (path === '') {
      this.status = 'save failed';
      return;
    }
    this.state.setScriptPath(this.profileId, path);
    this.status = picked.name;
    this.reload();
  }

  private editGlobalRules(): void {
    RuleFormSession.open({
      rules: this.state.globalRules.map((raw: string, i: number) => RuleDef.parse(raw, 'global-' + i.toString())),
      onSave: (rules: RuleDef[]) => {
        this.state.updateGlobalRules(this.profileId, this.useGlobal, rules.map((r: RuleDef) => r.rawValue()));
        this.refreshRecipe();
      }
    });
    ProfileNav.open('rule_form', '');
  }

  private async applyNow(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.status = '';
    try {
      const ok: boolean = await this.state.applyProfile(this.profileId);
      this.status = ok ? Strings.t(K.applied) : this.state.lastError();
      if (ok) {
        appliedSignatures.set(this.profileId, this.signature());
        this.hasChanges = false;
      }
    } finally {
      this.busy = false;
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
  scriptChip(label: string, selected: boolean, onTap: () => void) {
    Text(label)
      .fontSize(this.theme.scaled(13))
      .fontWeight(FontWeight.Medium)
      .fontColor(selected ? this.theme.colors.onPrimary : this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .borderRadius(18)
      .backgroundColor(selected ? this.theme.colors.primary : this.theme.colors.surfaceContainerHigh)
      .onClick(() => {
        onTap();
      })
  }

  @Builder
  scriptLibraryRow() {
    Card({ inset: 6, cornerRadius: PROFILE_CARD_RADIUS }) {
      Column() {
        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text(Strings.t(K.extendScript))
              .fontSize(this.theme.scaled(15))
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
            Text(this.boundScriptLabel())
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .padding({ left: 8, top: 8, bottom: 8 })
        }
        .width('100%')

        if (this.scripts.length > 0) {
          this.divider()
          Scroll() {
            Row({ space: 8 }) {
              this.scriptChip(Strings.t(K.none), this.scriptId === '', () => {
                this.chooseScript('');
                this.reload();
              })
              ForEach(this.scripts, (s: ScriptEntry) => {
                this.scriptChip(s.name, this.scriptId === s.id, () => {
                  this.chooseScript(s.id);
                  this.reload();
                })
              }, (s: ScriptEntry) => s.id + '|' + s.name + '|' + (this.scriptId === s.id ? '1' : '0'))
            }
            .padding({ left: 8, right: 8, top: 10, bottom: 10 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }

        this.divider()

        Row() {
          ActionButton({
            label: Strings.t(K.goToConfigureScript),
            variant: 'tonal',
            onTap: () => {
              if (!ProfileNav.open('scripts', '')) {
                this.status = Strings.t(K.serviceComingSoon) + ' (scripts)';
              }
            }
          })
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 8, bottom: 8 })
        .justifyContent(FlexAlign.Start)
      }
      .width('100%')
    }
  }

  @Builder
  fileRow(title: string, path: string, onPick: () => void, onClear: () => void) {
    Card({ inset: 6, cornerRadius: PROFILE_CARD_RADIUS }) {
      Column() {
        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text(title)
              .fontSize(this.theme.scaled(15))
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
            Text(path !== '' ? fileNameOf(path) : Strings.t(K.none))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .padding({ left: 8, top: 8, bottom: 8 })
        }
        .width('100%')

        this.divider()
        Row({ space: 10 }) {
          ActionButton({ label: Strings.t(K.file), variant: 'tonal', onTap: onPick })
          if (path !== '') {
            ActionButton({ label: Strings.t(K.delete), variant: 'text', onTap: onClear })
          }
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 8, bottom: 8 })
        .justifyContent(FlexAlign.Start)
      }
      .width('100%')
    }
  }

  @Builder
  codeCard(text: string, fill: string) {
    Card({ inset: 14, cornerRadius: PROFILE_CARD_RADIUS, fill: fill }) {
      Text(text)
        .fontSize(this.theme.scaled(11))
        .fontFamily('monospace')
        .fontColor(this.theme.colors.onSurfaceVariant)
        .width('100%')
        .copyOption(CopyOptions.LocalDevice)
    }
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Row({ space: 12 }) {
          Column({ space: 2 }) {
            if (this.label !== '') {
              Text(this.label)
                .fontSize(this.theme.scaled(20))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if (this.hasChanges || this.busy) {
            ActionButton({
              label: this.busy ? Strings.t(K.updatingProfiles) : Strings.t(K.applyNow),
              variant: 'filled',
              isEnabled: !this.busy,
              onTap: () => {
                this.applyNow();
              }
            })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 4, right: 0, top: 2, bottom: 2 })

        Card({ inset: 12, cornerRadius: 16 }) {
          Column({ space: 6 }) {
            SwitchRow({
              title: Strings.current() === 'zh' ? '使用全局规则' : 'Use global rules',
              isOn: this.useGlobal,
              onToggle: (enabled: boolean) => {
                this.useGlobal = enabled;
                this.state.updateGlobalRules(this.profileId, enabled, this.state.globalRules);
                this.refreshRecipe();
              }
            })
            ActionButton({
              label: Strings.current() === 'zh' ? '编辑全局规则' : 'Edit global rules',
              variant: 'tonal',
              onTap: () => { this.editGlobalRules(); }
            })
          }
        }
        SectionHeader({ title: Strings.t(K.script), inset: 4 })
        this.scriptLibraryRow()
        this.fileRow(Strings.t(K.file) + ' (' + Strings.t(K.extendScript) + ')', this.scriptPath, () => {
          this.pickScript();
        }, () => {
          this.state.setScriptPath(this.profileId, '');
          this.reload();
        })

        SectionHeader({ title: Strings.t(K.providers) + ' · ' + Strings.t(K.cache), inset: 4 })
        Card({ inset: 14, cornerRadius: PROFILE_CARD_RADIUS }) {
          Text(this.providersPath !== '' ? this.providersPath : Strings.t(K.none))
            .fontSize(this.theme.scaled(12))
            .fontFamily('monospace')
            .fontColor(this.theme.colors.onSurfaceVariant)
            .width('100%')
        }

        if (this.isUrl) {
          Card({ inset: 6, cornerRadius: PROFILE_CARD_RADIUS }) {
            SwitchRow({
              title: Strings.t(K.trustSubscription),
              subtitle: Strings.t(K.trustSubscriptionDesc),
              isOn: this.trustInbounds,
              onToggle: (value: boolean) => {
                this.trustInbounds = value;
                this.state.setTrustInbounds(this.profileId, value);
                this.refreshRecipe();
              }
            })
          }
        }

        SectionHeader({ title: Strings.t(K.overrideEntries), inset: 4 })
        Card({ inset: 4, cornerRadius: PROFILE_CARD_RADIUS }) {
          Column({ space: 6 }) {
            if (this.overrideCount >= 0) {
              Text(this.overrideCount.toString() + ' ' + Strings.t(K.overrideEntries))
                .fontSize(this.theme.scaled(14))
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .padding({ left: 10, right: 10, top: 8 })
              if (this.patchJson !== '') {
                Text(this.patchJson)
                  .fontSize(this.theme.scaled(11))
                  .fontFamily('monospace')
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .width('100%')
                  .padding({ left: 10, right: 10, bottom: 10 })
              }
            } else {
              Text('OverrideState not wired yet (RecipeHooks.setOverrideProvider) — recipe has no override patch')
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .width('100%')
                .padding(12)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }

        SectionHeader({ title: Strings.t(K.preview), inset: 4 })
        this.codeCard(this.recipeJson, 'container')

        if (this.status !== '') {
          Text(this.status)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .borderRadius(14)
            .backgroundColor(this.theme.colors.surfaceContainer)
        }

        Row({ space: 10 }) {
          ActionButton({
            label: Strings.t(K.preview),
            variant: 'tonal',
            onTap: () => {
              ProfileNav.open('profile_preview', this.profileId);
            }
          })
        }
        .width('100%')
        .justifyContent(FlexAlign.Start)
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
