/**
 * Profile resources hub (FlClash v0.9.7 `views/profiles/resources.dart`,
 * also the shell's "resources" More entry):
 *   basic:    added rules (→ 'rule_form'), script (→ 'editor')
 *   advanced: proxies (→ 'custom_profile'), rule providers (inline provider.list +
 *             update / inspect / dump / sideLoad), filters (→ 'filter_form'),
 *             icon sets (→ 'icon_sets')
 *   tools:    geo data update (geo.update MMDB / ASN / GEOSITE), validate selected
 *             profile (config.validate), dump rule set (ruleSet.dump), convert
 *             subscription check (convert.subscription)
 *
 * Routes owned by WS3b/other workstreams open through SubPageRegistry when they
 * exist; otherwise the row shows the honest "coming soon" state.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { ProfileItem } from '../../services/Models';
import { ProviderInfo, RuleSetInfo } from '../../services/models/ProfileModels';
import { FilterDef, RuleDef } from '../../services/models/EditorModels';
import { ProfilesState } from '../../services/state/ProfilesState';
import { FilterFormSession, RuleFormSession } from '../../services/state/EditorState';
import {
  convertSubscription,
  errorText,
  geoUpdate,
  providerList,
  providerSideLoad,
  providerUpdate,
  ruleSetCompile,
  ruleSetDump,
  ruleSetInspect,
  validateProfile
} from '../../services/ProfileApi';
import { SectionHeader } from '../common/SectionHeader';
import { ListRow } from '../common/ListRow';
import { ActionButton } from '../common/ActionButton';
import { Card } from '../common/Card';
import { RouteHost, routeAvailable } from './RouteHost';
import { PROFILE_CARD_RADIUS } from './ProfileTheme';

const GEO_KINDS: string[] = ['MMDB', 'ASN', 'GEOSITE'];

@Component
export struct ProfileResourcesPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop param: string = '';
  @State subRoute: string = '';
  @State subParam: string = '';
  @State status: string = '';
  @State ruleApplyError: string = '';
  private ruleSaveVersion: number = 0;
  @State busy: string = '';
  @State providers: ProviderInfo[] = [];
  @State providersLoaded: boolean = false;
  @State expandedProvider: string = '';
  @State sideLoadText: string = '';
  @State dumpText: string = '';
  private state: ProfilesState = ProfilesState.ensure();

  private selectedProfile(): ProfileItem | null {
    const selected: ProfileItem | null = this.state.selected();
    if (selected !== null) {
      return selected;
    }
    const all: ProfileItem[] = this.state.orderedItems();
    return all.length > 0 ? all[0] : null;
  }

  private openRoute(id: string, param: string = ''): void {
    if (!routeAvailable(id)) {
      this.status = Strings.t(K.serviceComingSoon) + ' (' + id + ')';
      return;
    }
    this.status = '';
    this.subRoute = id;
    this.subParam = param;
  }

  private addedRulesCountLabel(): string {
    const item: ProfileItem | null = this.selectedProfile();
    if (item === null) {
      return '';
    }
    const n: number = this.state.addedRulesOf(item.id).length;
    return n > 0 ? n.toString() : '';
  }

  private filtersCountLabel(): string {
    const item: ProfileItem | null = this.selectedProfile();
    if (item === null) {
      return '';
    }
    const n: number = this.state.filtersOf(item.id).length;
    return n > 0 ? n.toString() : '';
  }

  /** Stored raw added rules → RuleDefs for RuleFormSession. */
  private ruleDefsOf(profileId: string): RuleDef[] {
    const raw: string[] = this.state.addedRulesOf(profileId);
    const out: RuleDef[] = [];
    for (let i = 0; i < raw.length; i++) {
      out.push(RuleDef.parse(raw[i], 'rule-' + i.toString()));
    }
    return out;
  }

  /**
   * Prime RuleFormSession with the profile's added rules and push 'rule_form';
   * onSave writes the edited list (raw rule strings) back to the profile meta.
   */
  private openRuleForm(): void {
    if (!routeAvailable('rule_form')) {
      this.status = Strings.t(K.serviceComingSoon) + ' (rule_form)';
      return;
    }
    const item: ProfileItem | null = this.selectedProfile();
    if (item === null) {
      this.status = Strings.t(K.nullProfileDesc);
      return;
    }
    const profileId: string = item.id;
    RuleFormSession.open({
      rules: this.ruleDefsOf(profileId),
      onSave: (rules: RuleDef[]) => {
        const raw: string[] = [];
        for (let i = 0; i < rules.length; i++) {
          raw.push(rules[i].rawValue());
        }
        this.state.setAddedRules(profileId, raw);
        this.ruleApplyError = '';
        this.ruleSaveVersion++;
        this.applyAddedRules(profileId, this.ruleSaveVersion);
      }
    });
    this.openRoute('rule_form', '');
  }

  private async applyAddedRules(profileId: string, version: number): Promise<void> {
    try {
      const ok: boolean = await this.state.reapplyIfSelected(profileId);
      if (!ok && version === this.ruleSaveVersion) {
        this.ruleApplyError = this.state.lastError();
      }
    } catch (err) {
      if (version === this.ruleSaveVersion) {
        this.ruleApplyError = errorText(err) || this.state.lastError();
      }
    }
  }

  /** Prime FilterFormSession with the profile's filters and push 'filter_form'. */
  private openFilterForm(): void {
    if (!routeAvailable('filter_form')) {
      this.status = Strings.t(K.serviceComingSoon) + ' (filter_form)';
      return;
    }
    const item: ProfileItem | null = this.selectedProfile();
    if (item === null) {
      this.status = Strings.t(K.nullProfileDesc);
      return;
    }
    const profileId: string = item.id;
    FilterFormSession.open({
      filters: this.state.filtersOf(profileId),
      onSave: (filters: FilterDef[]) => {
        this.state.setFilters(profileId, filters);
        this.status = Strings.t(K.filters) + ': ' + filters.length.toString();
      }
    });
    this.openRoute('filter_form', '');
  }

  private async loadProviders(): Promise<void> {
    this.busy = 'providers';
    this.status = '';
    try {
      this.providers = await providerList();
      this.providersLoaded = true;
    } catch (err) {
      this.status = errorText(err);
    } finally {
      this.busy = '';
    }
  }

  private async doGeo(kind: string): Promise<void> {
    if (this.busy !== '') {
      return;
    }
    this.busy = 'geo';
    this.status = Strings.t(K.geoResources) + ': ' + kind + '…';
    try {
      await geoUpdate(kind);
      this.status = Strings.t(K.geoUpdated, [kind]);
    } catch (err) {
      this.status = kind + ': ' + errorText(err);
    } finally {
      this.busy = '';
    }
  }

  private async doValidate(): Promise<void> {
    const item: ProfileItem | null = this.selectedProfile();
    if (item === null) {
      this.status = Strings.t(K.nullProfileDesc);
      return;
    }
    this.busy = 'validate';
    this.status = 'config.validate…';
    try {
      // age-encrypted profiles are rewritten in place before validating (FlClash validateProfile)
      const decryptError: string = await this.state.ensureDecrypted(item);
      if (decryptError !== '') {
        this.status = decryptError;
        return;
      }
      const issues = await validateProfile(item.path);
      this.status = issues.length === 0 ? (item.name + ': OK')
        : issues.map((issue) => '• ' + (issue.path !== '' ? issue.path + ': ' : '') + issue.message).join('\n');
    } catch (err) {
      this.status = errorText(err);
    } finally {
      this.busy = '';
    }
  }

  private async doDump(): Promise<void> {
    const item: ProfileItem | null = this.selectedProfile();
    if (item === null) {
      this.status = Strings.t(K.nullProfileDesc);
      return;
    }
    this.busy = 'dump';
    this.status = 'ruleSet.dump…';
    try {
      const text: string = await ruleSetDump(item.path);
      this.dumpText = text.length > 4000 ? text.substring(0, 4000) + '\n…' : text;
      this.status = this.dumpText === '' ? Strings.t(K.ruleSetEmptyTip) : (item.name + ': ' + text.length.toString() + ' chars');
    } catch (err) {
      this.status = errorText(err);
    } finally {
      this.busy = '';
    }
  }

  private async doConvertSubscription(): Promise<void> {
    const item: ProfileItem | null = this.selectedProfile();
    if (item === null) {
      this.status = Strings.t(K.nullProfileDesc);
      return;
    }
    this.busy = 'convert';
    try {
      const proxies: Object[] = await convertSubscription(item.path);
      this.status = 'convert.subscription: ' + proxies.length.toString() + ' ' + Strings.t(K.proxies);
    } catch (err) {
      this.status = errorText(err);
    } finally {
      this.busy = '';
    }
  }

  private async doProviderUpdate(p: ProviderInfo): Promise<void> {
    this.busy = p.name;
    this.status = p.name + '…';
    try {
      await providerUpdate(p.name);
      this.status = p.name + ': ' + Strings.t(K.update);
      this.providers = await providerList();
    } catch (err) {
      this.status = p.name + ': ' + errorText(err);
    } finally {
      this.busy = '';
    }
  }

  private async doProviderInspect(p: ProviderInfo): Promise<void> {
    this.busy = p.name;
    try {
      const info: RuleSetInfo | null = await ruleSetInspect(p.name);
      this.status = info === null ? p.name : (p.name + ': ' + info.behavior + ' / ' + info.format);
    } catch (err) {
      this.status = p.name + ': ' + errorText(err);
    } finally {
      this.busy = '';
    }
  }

  /** F16 / Gap 8: `ruleSet.compile {name}` from the rule-provider row. */
  private async doProviderCompile(p: ProviderInfo): Promise<void> {
    if (this.busy !== '') {
      return;
    }
    this.busy = p.name;
    this.status = p.name + ': ruleSet.compile…';
    try {
      const info: RuleSetInfo | null = await ruleSetCompile(p.name);
      this.status = info === null ? (p.name + ': compiled')
        : (p.name + ': compiled ' + info.behavior + ' / ' + info.format);
    } catch (err) {
      this.status = p.name + ': ' + errorText(err);
    } finally {
      this.busy = '';
    }
  }

  private async doProviderSideLoad(p: ProviderInfo): Promise<void> {
    if (this.sideLoadText.trim() === '') {
      return;
    }
    this.busy = p.name;
    this.status = p.name + ': provider.sideLoad…';
    try {
      await providerSideLoad(p.name, this.sideLoadText);
      this.sideLoadText = '';
      this.status = p.name + ': OK';
      this.providers = await providerList();
    } catch (err) {
      this.status = p.name + ': ' + errorText(err);
    } finally {
      this.busy = '';
    }
  }

  @Builder
  rowDivider() {
    Divider()
      .color(this.theme.colors.outlineVariant)
      .strokeWidth(0.5)
      .opacity(0.6)
      .margin({ left: 12, right: 12 })
  }

  @Builder
  hub() {
    Scroll() {
      Column({ space: 12 }) {
        Column() {
          SectionHeader({ title: Strings.t(K.resourcesBasic), inset: 4 })
          Card({ inset: 4, cornerRadius: PROFILE_CARD_RADIUS }) {
            Column() {
              ListRow({
                title: Strings.t(K.addedRules),
                icon: $r('app.media.ic_logs'),
                subtitle: this.addedRulesCountLabel(),
                onTap: () => {
                  this.openRuleForm();
                }
              })
              this.rowDivider()
              ListRow({
                title: Strings.t(K.script),
                icon: $r('app.media.ic_edit'),
                subtitle: this.state.scripts.length > 0 ? this.state.scripts.length.toString() : '',
                onTap: () => {
                  this.openRoute('scripts', '');
                }
              })
            }
            .width('100%')
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        if (this.ruleApplyError !== '') {
          Text(Strings.t(K.applyNow) + ' · ' + Strings.t(K.error) + ': ' + this.ruleApplyError)
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .borderRadius(14)
            .backgroundColor(this.theme.colors.surfaceContainer)
        }

        Column() {
          SectionHeader({ title: Strings.t(K.resourcesAdvanced), inset: 4 })
          Card({ inset: 4, cornerRadius: PROFILE_CARD_RADIUS }) {
            Column() {
              ListRow({
                title: Strings.t(K.proxies),
                icon: $r('app.media.ic_tab_proxies'),
                onTap: () => {
                  this.openRoute('custom_profile', '');
                }
              })
              this.rowDivider()
              ListRow({
                title: Strings.t(K.ruleProviders) + ' / ' + Strings.t(K.providers),
                icon: $r('app.media.ic_resources'),
                subtitle: this.providersLoaded ? this.providers.length.toString() : '',
                showChevron: true,
                onTap: () => {
                  this.loadProviders();
                }
              })
              this.rowDivider()
              ListRow({
                title: Strings.t(K.filters),
                icon: $r('app.media.ic_settings'),
                subtitle: this.filtersCountLabel(),
                onTap: () => {
                  this.openFilterForm();
                }
              })
              this.rowDivider()
              ListRow({
                title: Strings.t(K.iconSets),
                icon: $r('app.media.ic_theme'),
                onTap: () => {
                  this.openRoute('icon_sets', '');
                }
              })
            }
            .width('100%')
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        if (this.providersLoaded) {
          Column({ space: 8 }) {
            ForEach(this.providers, (p: ProviderInfo) => {
              Card({ inset: 14, cornerRadius: 16, fill: 'container' }) {
                Column({ space: 8 }) {
                  Row({ space: 8 }) {
                    Column({ space: 2 }) {
                      Text(p.name)
                        .fontSize(this.theme.scaled(15))
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.theme.colors.onSurface)
                        .fontFamily(this.theme.fontFamily)
                      Text(p.type + ' · ' + p.vehicleType + ' · ' + p.count.toString()
                        + (p.behavior !== '' ? ' · ' + p.behavior : '')
                        + (p.format !== '' ? ' / ' + p.format : ''))
                        .fontSize(this.theme.scaled(12))
                        .fontColor(this.theme.colors.onSurfaceVariant)
                        .fontFamily(this.theme.fontFamily)
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)
                    if (p.subscriptionInfo !== null) {
                      Text(p.subscriptionInfo.total > 0 ? (p.subscriptionInfo.used() / p.subscriptionInfo.total * 100).toFixed(0) + '%' : '')
                        .fontSize(this.theme.scaled(12))
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.theme.colors.primary)
                    }
                  }
                  .width('100%')

                  if (this.expandedProvider === p.name) {
                    Row({ space: 8 }) {
                      ActionButton({
                        label: Strings.t(K.update),
                        variant: 'tonal',
                        isEnabled: this.busy === '',
                        onTap: () => {
                          this.doProviderUpdate(p);
                        }
                      })
                      if (p.type === 'rule') {
                        ActionButton({
                          label: 'inspect',
                          variant: 'tonal',
                          isEnabled: this.busy === '',
                          onTap: () => {
                            this.doProviderInspect(p);
                          }
                        })
                        ActionButton({
                          label: 'compile',
                          variant: 'tonal',
                          isEnabled: this.busy === '',
                          onTap: () => {
                            this.doProviderCompile(p);
                          }
                        })
                      }
                    }
                    .width('100%')
                    Row({ space: 8 }) {
                      TextArea({ text: this.sideLoadText, placeholder: Strings.t(K.paste) })
                        .layoutWeight(1)
                        .height(84)
                        .fontSize(this.theme.scaled(12))
                        .fontColor(this.theme.colors.onSurface)
                        .placeholderColor(this.theme.colors.outline)
                        .backgroundColor(this.theme.colors.surface)
                        .borderRadius(10)
                        .onChange((value: string) => {
                          this.sideLoadText = value;
                        })
                    }
                    .width('100%')
                    Row({ space: 8 }) {
                      ActionButton({
                        label: 'provider.sideLoad',
                        variant: 'tonal',
                        isEnabled: this.busy === '' && this.sideLoadText.trim() !== '',
                        onTap: () => {
                          this.doProviderSideLoad(p);
                        }
                      })
                      ActionButton({
                        label: Strings.t(K.close),
                        variant: 'text',
                        onTap: () => {
                          this.expandedProvider = '';
                        }
                      })
                    }
                    .width('100%')
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                .onClick(() => {
                  this.expandedProvider = this.expandedProvider === p.name ? '' : p.name;
                })
              }
            }, (p: ProviderInfo) => p.name + '|' + (this.expandedProvider === p.name ? '1' : '0'))
          }
          .width('100%')
        }

        Column() {
          SectionHeader({ title: Strings.t(K.geoResources), inset: 4 })
          Row({ space: 8 }) {
            ForEach(GEO_KINDS, (kind: string) => {
              Row() {
                ActionButton({
                  label: kind,
                  variant: 'tonal',
                  isEnabled: this.busy === '',
                  onTap: () => {
                    this.doGeo(kind);
                  }
                })
              }
              .layoutWeight(1)
              .justifyContent(FlexAlign.Center)
            }, (kind: string) => kind)
          }
          .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Column() {
          SectionHeader({ title: Strings.t(K.tools), inset: 4 })
          Row({ space: 8 }) {
            ActionButton({
              label: 'validate',
              variant: 'tonal',
              isEnabled: this.busy === '',
              onTap: () => {
                this.doValidate();
              }
            })
            ActionButton({
              label: 'ruleSet.dump',
              variant: 'tonal',
              isEnabled: this.busy === '',
              onTap: () => {
                this.doDump();
              }
            })
          }
          .width('100%')
          Row({ space: 8 }) {
            ActionButton({
              label: 'convert',
              variant: 'tonal',
              isEnabled: this.busy === '',
              onTap: () => {
                this.doConvertSubscription();
              }
            })
          }
          .width('100%')
          .margin({ top: 8 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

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
        if (this.dumpText !== '') {
          Card({ inset: 14, cornerRadius: 16, fill: 'container' }) {
            Text(this.dumpText)
              .fontSize(this.theme.scaled(11))
              .fontFamily('monospace')
              .fontColor(this.theme.colors.onSurfaceVariant)
              .width('100%')
              .copyOption(CopyOptions.LocalDevice)
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 32 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
  }

  build() {
    Stack() {
      if (this.subRoute !== '') {
        RouteHost({
          route: this.subRoute,
          param: this.subParam,
          onBack: () => {
            this.subRoute = '';
          }
        })
      } else {
        this.hub()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
