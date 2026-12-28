/**
 * Access control — per-app VPN split (FlClash v0.9.7 `views/access.dart`,
 * `models/config.dart AccessControlProps`).
 *
 * Two modes:
 *   acceptSelected (whitelist) → acceptList  → VpnConfig.trustedApplications
 *   rejectSelected (blacklist) → rejectList  → VpnConfig.blockedApplications
 *
 * Changes apply immediately to `AccessPolicy` (filesDir/access-control.json);
 * the VPN extension reads `AccessPolicy.get().vpnPolicy()` when it builds its
 * VpnConfig (integration hook — see services/AccessPolicy.ets).
 *
 * App picker: `AppList.load()` uses `bundleManager.getInstalledBundleList`.
 * On HarmonyOS NEXT a normal app is usually denied (201); the page then shows
 * the permission notice plus manual bundle-name entry (comma/newline list),
 * which still fills the accept/reject lists.
 */
import { common } from '@kit.AbilityKit';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AccessPolicy } from '../../services/AccessPolicy';
import { AppList } from '../../services/AppList';
import {
  AccessControlConfig,
  AppEntry,
  AppListResult,
  parseBundleNames
} from '../../services/models/ToolsModels';
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { SwitchRow } from '../common/SwitchRow';
import { SegmentedControl } from '../common/SegmentedControl';
import { SearchField } from '../common/SearchField';
import { LoadingRow } from '../common/LoadingRow';
import { EmptyState } from '../common/EmptyState';
import { ActionButton } from '../common/ActionButton';
import { Glyph } from '../common/Glyph';

@Component
export struct AccessPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State draft: AccessControlConfig = new AccessControlConfig();
  @State apps: AppEntry[] = [];
  @State loading: boolean = true;
  @State permissionDenied: boolean = false;
  @State query: string = '';
  @State showOptions: boolean = false;
  @State manualText: string = '';
  @State notice: string = '';
  private policy: AccessPolicy = AccessPolicy.get();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext | undefined = this.hostContext();
    if (ctx !== undefined) {
      this.policy.init(ctx.filesDir);
    }
    this.draft = this.policy.current();
    this.unsub = this.policy.subscribe((c: AccessControlConfig) => {
      this.draft = c;
    });
    this.loadApps();
    this.ensureSelectedPresent();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private hostContext(): common.UIAbilityContext | undefined {
    try {
      const ctx = this.getUIContext().getHostContext();
      return ctx as common.UIAbilityContext;
    } catch (err) {
      return undefined;
    }
  }

  private async loadApps(): Promise<void> {
    this.loading = true;
    const res: AppListResult = await AppList.load();
    this.apps = res.apps;
    this.permissionDenied = res.permissionDenied;
    this.loading = false;
    this.ensureSelectedPresent();
  }

  /** Adds selected bundle names that are not in the installed list as pinned rows. */
  private ensureSelectedPresent(): void {
    const current: string[] = this.draft.currentList();
    const missing: string[] = [];
    for (let i = 0; i < current.length; i++) {
      if (!this.hasApp(current[i])) {
        missing.push(current[i]);
      }
    }
    if (missing.length === 0) {
      return;
    }
    AppList.resolveAll(missing).then((resolved: AppEntry[]) => {
      const next: AppEntry[] = this.apps.slice();
      for (let i = 0; i < resolved.length; i++) {
        if (!this.hasApp(resolved[i].bundleName)) {
          next.push(resolved[i]);
        }
      }
      this.apps = next;
    });
  }

  private hasApp(bundleName: string): boolean {
    for (let i = 0; i < this.apps.length; i++) {
      if (this.apps[i].bundleName === bundleName) {
        return true;
      }
    }
    return false;
  }

  private commit(next: AccessControlConfig): void {
    this.draft = next;
    this.policy.update(next);
    this.ensureSelectedPresent();
  }

  private toggleApp(bundleName: string): void {
    const next: AccessControlConfig = this.draft.clone();
    const list: string[] = next.currentList();
    const at: number = list.indexOf(bundleName);
    if (at >= 0) {
      list.splice(at, 1);
    } else {
      list.push(bundleName);
    }
    next.setCurrentList(list);
    this.commit(next);
  }

  private selectedCount(): number {
    return this.draft.currentList().length;
  }

  private visibleApps(): AppEntry[] {
    const q: string = this.query.trim().toLowerCase();
    const selected: AppEntry[] = [];
    const rest: AppEntry[] = [];
    for (let i = 0; i < this.apps.length; i++) {
      const app: AppEntry = this.apps[i];
      const isSel: boolean = this.draft.hasInCurrent(app.bundleName);
      if (!isSel && this.draft.filterSystemApp && app.systemApp) {
        continue;
      }
      if (q !== '' && app.label.toLowerCase().indexOf(q) < 0
        && app.bundleName.toLowerCase().indexOf(q) < 0) {
        continue;
      }
      if (isSel) {
        selected.push(app);
      } else {
        rest.push(app);
      }
    }
    const byName = (a: AppEntry, b: AppEntry): number => {
      const al: string = a.label.toLowerCase();
      const bl: string = b.label.toLowerCase();
      return al < bl ? -1 : (al > bl ? 1 : 0);
    };
    if (this.draft.sort === 'name') {
      selected.sort(byName);
      rest.sort(byName);
    }
    return selected.concat(rest);
  }

  private allVisibleSelected(): boolean {
    const list: AppEntry[] = this.visibleApps();
    if (list.length === 0) {
      return false;
    }
    for (let i = 0; i < list.length; i++) {
      if (!this.draft.hasInCurrent(list[i].bundleName)) {
        return false;
      }
    }
    return true;
  }

  private toggleSelectAll(): void {
    const visible: AppEntry[] = this.visibleApps();
    if (visible.length === 0) {
      return;
    }
    const next: AccessControlConfig = this.draft.clone();
    const list: string[] = next.currentList();
    const selectAll: boolean = !this.allVisibleSelected();
    for (let i = 0; i < visible.length; i++) {
      const name: string = visible[i].bundleName;
      const at: number = list.indexOf(name);
      if (selectAll && at < 0) {
        list.push(name);
      } else if (!selectAll && at >= 0) {
        list.splice(at, 1);
      }
    }
    next.setCurrentList(list);
    this.commit(next);
  }

  private addManual(): void {
    const names: string[] = parseBundleNames(this.manualText.replace(/,/g, '\n'));
    if (names.length === 0) {
      this.notice = Strings.t(K.clipboardNoPackageNames);
      return;
    }
    const next: AccessControlConfig = this.draft.clone();
    const list: string[] = next.currentList();
    for (let i = 0; i < names.length; i++) {
      if (list.indexOf(names[i]) < 0) {
        list.push(names[i]);
      }
    }
    next.setCurrentList(list);
    this.manualText = '';
    this.notice = '';
    this.commit(next);
  }

  private avatarColor(app: AppEntry): string {
    if (this.theme.isDark) {
      return `hsl(${app.hue()}, 35%, 32%)`;
    }
    return `hsl(${app.hue()}, 45%, 82%)`;
  }

  private modeDesc(): string {
    if (!this.draft.enable) {
      return Strings.t(K.accessControlDisabledDesc);
    }
    return this.draft.mode === 'acceptSelected'
      ? Strings.t(K.accessControlAllowDesc)
      : Strings.t(K.accessControlNotAllowDesc);
  }

  private primaryTint(): string {
    const hex: string = this.theme.colors.primary;
    return hex.length === 7 ? '#26' + hex.substring(1) : hex;
  }

  @Builder
  statusCard() {
    Card({ inset: 12 }) {
      Column({ space: 10 }) {
        Row({ space: 12 }) {
          Stack({ alignContent: Alignment.Center }) {
            Glyph({ icon: $r('app.media.ic_tools_access'), iconSize: 20, tint: this.theme.colors.onSurfaceVariant })
          }
          .width(40)
          .height(40)
          .borderRadius(12)
          .backgroundColor(this.theme.colors.surfaceContainer)

          Text(Strings.t(K.accessControl))
            .fontSize(this.theme.scaled(16))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.draft.enable })
            .selectedColor(this.theme.colors.primary)
            .switchPointColor(this.theme.colors.onPrimary)
            .onChange((value: boolean) => {
              if (value !== this.draft.enable) {
                const next: AccessControlConfig = this.draft.clone();
                next.enable = value;
                this.commit(next);
              }
            })
        }
        .width('100%')
        .padding({ left: 4, right: 4, top: 4, bottom: 2 })
        .alignItems(VerticalAlign.Center)

        SegmentedControl({
          options: [Strings.t(K.whitelistMode), Strings.t(K.blacklistMode)],
          values: ['acceptSelected', 'rejectSelected'],
          selected: this.draft.mode,
          onSelect: (value: string) => {
            if (value !== this.draft.mode) {
              const next: AccessControlConfig = this.draft.clone();
              next.mode = value;
              this.commit(next);
              this.ensureSelectedPresent();
            }
          }
        })

        Row({ space: 4 }) {
          Blank()

          Text(this.allVisibleSelected() ? Strings.t(K.cancelSelectAll) : Strings.t(K.selectAll))
            .fontSize(this.theme.scaled(13))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .opacity(this.visibleApps().length > 0 ? 1 : 0.4)
            .onClick(() => {
              this.toggleSelectAll();
            })

          Text(Strings.t(K.options))
            .fontSize(this.theme.scaled(13))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .onClick(() => {
              this.showOptions = !this.showOptions;
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.showOptions) {
          Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
          Column({ space: 8 }) {
            Text(Strings.t(K.sort))
              .fontSize(this.theme.scaled(12))
              .fontFamily(this.theme.fontFamily)
              .fontColor(this.theme.colors.onSurfaceVariant)
              .width('100%')
            SegmentedControl({
              options: ['A-Z', Strings.t(K.time)],
              values: ['name', 'time'],
              selected: this.draft.sort === 'name' ? 'name' : 'time',
              onSelect: (value: string) => {
                const next: AccessControlConfig = this.draft.clone();
                next.sort = value;
                this.commit(next);
              }
            })
            SwitchRow({
              title: Strings.t(K.systemApp),
              subtitle: Strings.t(K.source),
              isOn: !this.draft.filterSystemApp,
              onToggle: (value: boolean) => {
                const next: AccessControlConfig = this.draft.clone();
                next.filterSystemApp = !value;
                this.commit(next);
              }
            })
          }
          .width('100%')
        }
      }
      .width('100%')
    }
  }

  @Builder
  appRow(app: AppEntry) {
    Row({ space: 12 }) {
      // Initial avatar (app icons of other bundles are not readable on HarmonyOS NEXT)
      Stack({ alignContent: Alignment.Center }) {
        Text(app.initial())
          .fontSize(this.theme.scaled(16))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
      }
      .width(44)
      .height(44)
      .borderRadius(12)
      .backgroundColor(this.avatarColor(app))

      Column({ space: 2 }) {
        Text(app.label)
          .fontSize(this.theme.scaled(16))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(app.bundleName)
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Stack({ alignContent: Alignment.Center }) {
        if (this.draft.hasInCurrent(app.bundleName)) {
          Glyph({ icon: $r('app.media.ic_check'), iconSize: 16, tint: this.theme.colors.onPrimary })
        }
      }
      .width(24)
      .height(24)
      .borderRadius(6)
      .backgroundColor(this.draft.hasInCurrent(app.bundleName) ? this.theme.colors.primary : '#00000000')
      .border({ width: 2, color: this.draft.hasInCurrent(app.bundleName) ? this.theme.colors.primary : this.theme.colors.outline })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 11, bottom: 11 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.toggleApp(app.bundleName);
    })
  }

  @Builder
  manualAddCard() {
    Card({ inset: 12 }) {
      Column({ space: 8 }) {
        Text(Strings.t(K.appAccessControl))
          .fontSize(this.theme.scaled(16))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
        Text(Strings.t(K.installedAppsPermissionDesc))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
        Text(Strings.t(K.manualBundleNameHint))
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
        TextInput({
          text: this.manualText,
          placeholder: 'com.example.app, com.example.two'
        })
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurface)
          .placeholderColor(this.theme.colors.outline)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .borderRadius(12)
          .onChange((value: string) => {
            this.manualText = value;
          })
        Row({ space: 8 }) {
          if (this.notice !== '') {
            Text(this.notice)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
              .layoutWeight(1)
          } else {
            Blank()
          }
          ActionButton({
            label: Strings.t(K.add),
            variant: 'tonal',
            isEnabled: this.manualText.trim() !== '',
            onTap: () => {
              this.addManual();
            }
          })
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  footerBar() {
    Row({ space: 12 }) {
      Glyph({
        icon: this.draft.enable ? $r('app.media.ic_tools_access') : $r('app.media.ic_tools_about'),
        iconSize: 20,
        tint: this.theme.colors.onSurfaceVariant
      })
      Text(this.modeDesc())
        .fontSize(this.theme.scaled(13))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)

      if (this.draft.enable) {
        Text(Strings.t(K.accessControlSelectedCount, [this.selectedCount()]))
          .fontSize(this.theme.scaled(12))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(12)
          .backgroundColor(this.primaryTint())
      } else {
        Text(Strings.t(K.turnOn))
          .fontSize(this.theme.scaled(13))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.onPrimaryContainer)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .borderRadius(16)
          .backgroundColor(this.theme.colors.primaryContainer)
          .onClick(() => {
            const next: AccessControlConfig = this.draft.clone();
            next.enable = true;
            this.commit(next);
          })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .backgroundColor(this.theme.colors.background)
    .border({ width: { top: 0.5 }, color: this.theme.colors.outlineVariant })
  }

  build() {
    Column() {
      Scroll() {
        Column() {
          Column() {
            this.statusCard()
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8 })

          if (this.permissionDenied || this.apps.length === 0) {
            Column() {
              if (!this.loading) {
                this.manualAddCard()
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 12 })
          }

          Column() {
            SectionHeader({ title: Strings.t(K.appAccessControl), inset: 4 })
            SearchField({
              text: this.query,
              placeholder: Strings.t(K.search),
              onTextChange: (value: string) => {
                this.query = value;
              }
            })
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 8 })

          if (this.loading) {
            LoadingRow({ label: Strings.t(K.loading) })
          } else if (this.visibleApps().length === 0) {
            EmptyState({
              title: Strings.t(K.noData),
              description: this.apps.length === 0 ? Strings.t(K.installedAppsPermissionRequired) : '',
              icon: $r('app.media.ic_tools_access')
            })
          } else {
            Column() {
              Card({ inset: 4 }) {
                Column() {
                  ForEach(this.visibleApps(), (app: AppEntry) => {
                    this.appRow(app)
                  }, (app: AppEntry) => app.bundleName + (this.draft.hasInCurrent(app.bundleName) ? ':1' : ':0'))
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16 })
            .opacity(this.draft.enable ? 1 : 0.6)
          }
        }
        .width('100%')
        .padding({ bottom: 28 })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      this.footerBar()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
