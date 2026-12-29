/**
 * Profiles tab (WS3 rewrite) — FlClash v0.9.7 `views/profiles/profiles.dart` parity:
 *
 *  - cards: label, type, selection marker, subscription usage bar + expiry,
 *    last update time, actions (apply / update / edit / more → preview, extend,
 *    copy link, delete)
 *  - add: QR scan (ScanKit), file picker, link / pasted batch, clipboard, custom
 *  - pull-less "update all", reorder sheet
 *  - header shortcuts to the profile resources hub and the preview / edit /
 *    extend sub-pages (rendered in place via RouteHost + ProfileNav, because
 *    Shell.push is private to the shell).
 */
import { common } from '@kit.AbilityKit';
import { ThemeManager, ThemeSnapshot } from '../services/ThemeManager';
import { Strings, K } from '../services/Strings';
import { AppStore } from '../services/AppStore';
import { ProfileItem } from '../services/Models';
import { ProfileMeta, daysLeft, formatAgo, formatTraffic } from '../services/models/ProfileModels';
import { ProfilesState, ImportOutcome } from '../services/state/ProfilesState';
import { copyToClipboard, saveTextFile } from '../services/ProfileApi';
import { ProfileCard, ProfileCardModel } from './profiles/ProfileCard';
import { AddProfileSheet, ADD_QR, ADD_FILE, ADD_CUSTOM } from './profiles/AddProfileSheet';
import { OptionsSheet, OptionItem } from './profiles/OptionsSheet';
import { RouteHost, ProfileNav } from './profiles/RouteHost';
import { EmptyState } from './common/EmptyState';
import { BottomSheet } from './common/Sheet';
import { AppDialog } from './common/Dialog';
import { ActionButton } from './common/ActionButton';
import { HeaderAction } from './common/HeaderAction';

@Component
export struct ProfilesView {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State cards: ProfileCardModel[] = [];
  @State selectedId: string = '';
  @State coreConnected: boolean = false;
  @State busy: boolean = false;
  @State message: string = '';
  @State addVisible: boolean = false;
  @State sortVisible: boolean = false;
  @State optionsVisible: boolean = false;
  @State optionsTitle: string = '';
  @State optionsItems: OptionItem[] = [];
  @State confirmDeleteVisible: boolean = false;
  private pendingDeleteId: string = '';
  @State overlayRoute: string = '';
  @State overlayParam: string = '';
  private store: AppStore = AppStore.get();
  private state: ProfilesState = ProfilesState.ensure();
  private optionsProfileId: string = '';
  private unsub: (() => void) | null = null;
  private mounted: boolean = false;
  @State areaVisible: boolean = false;

  aboutToAppear(): void {
    this.mounted = true;
    this.state = ProfilesState.ensure();
    ProfileNav.setHandler((route: string, param: string) => {
      this.overlayRoute = route;
      this.overlayParam = param;
    });
    this.updateVisibility();
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.areaVisible = false;
    this.updateVisibility();
    ProfileNav.setHandler(null);
  }

  /** Tabs keep inactive children mounted; only sync while this tab is on screen. */
  private updateVisibility(): void {
    if (this.mounted && this.areaVisible) {
      if (this.unsub === null) {
        this.unsub = this.store.subscribe(() => {
          this.sync();
        }, ['profiles', 'core']);
      }
      this.sync();
      return;
    }
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private sync(): void {
    const now: number = Date.now();
    const items: ProfileItem[] = this.state.orderedItems();
    const cards: ProfileCardModel[] = [];
    for (const item of items) {
      const meta: ProfileMeta = this.state.metaOf(item.id);
      const card: ProfileCardModel = new ProfileCardModel();
      card.id = item.id;
      card.label = item.name;
      card.type = item.type;
      card.url = item.url !== undefined ? item.url : '';
      card.selected = item.id === this.store.selectedProfileId;
      card.updating = this.state.isUpdating(item.id);
      const last: number = meta.lastUpdateMs > item.updatedAt ? meta.lastUpdateMs : item.updatedAt;
      card.updatedAt = last;
      card.agoText = last > 0 ? formatAgo(last, now) : '';
      card.autoUpdate = meta.autoUpdate;
      card.trustInbounds = meta.trustInbounds;
      const info = meta.subscriptionInfo;
      if (item.type === 'url' && info !== null && (info.total > 0 || info.used() > 0 || info.expire > 0)) {
        card.hasUserinfo = true;
        card.usedText = formatTraffic(info.used());
        card.totalText = info.total > 0 ? formatTraffic(info.total) : '';
        card.usageRatio = info.ratio();
        const expireMs: number = info.expireMs();
        if (expireMs > 0) {
          const days: number = daysLeft(expireMs, now);
          card.expireText = expireMs <= now ? 'expired' : Strings.t(K.profileDaysLeft, [days]);
          card.expireSoon = days <= 7;
        }
      }
      cards.push(card);
    }
    // Traffic ticks also notify this view. Only publish a changed projection.
    if (cards.length !== this.cards.length || cards.some((card: ProfileCardModel, index: number) => {
      const previous = this.cards[index];
      return previous.url !== card.url || previous.trustInbounds !== card.trustInbounds ||
        previous.key() !== card.key();
    })) {
      this.cards = cards;
    }
    this.selectedId = this.store.selectedProfileId;
    this.coreConnected = this.store.coreState === 'connected';
  }

  private hostContext(): common.Context | undefined {
    return this.getUIContext().getHostContext();
  }

  private async applyProfile(id: string): Promise<void> {
    this.busy = true;
    this.message = '';
    const ok: boolean = await this.state.applyProfile(id);
    if (!ok && this.coreConnected) {
      this.message = this.state.lastError();
    }
    this.busy = false;
    this.sync();
  }

  private async updateProfile(id: string): Promise<void> {
    this.message = '';
    const ok: boolean = await this.state.updateProfile(id);
    this.message = ok ? '' : (this.state.lastError() !== 'apply failed' ? this.state.lastError() : Strings.t(K.updateFailed));
    this.sync();
  }

  private async updateAll(): Promise<void> {
    this.busy = true;
    this.message = '';
    await this.state.updateAll();
    this.message = this.state.message;
    this.busy = false;
    this.sync();
  }

  private openOptions(item: ProfileCardModel): void {
    this.optionsProfileId = item.id;
    this.optionsTitle = item.label;
    const items: OptionItem[] = [
      new OptionItem('preview', Strings.t(K.preview), false, $r('app.media.ic_search')),
      new OptionItem('extend', Strings.t(K.extend), false, $r('app.media.ic_settings'))
    ];
    if (item.type === 'custom') {
      items.push(new OptionItem('custom', Strings.t(K.customProfile), false, $r('app.media.ic_edit')));
    }
    if (item.type === 'url') {
      items.push(new OptionItem('copy_url', Strings.t(K.originalUrl), false, $r('app.media.ic_resources')));
    }
    items.push(new OptionItem('export', Strings.t(K.exportFile), false, $r('app.media.ic_tools_backup')));
    items.push(new OptionItem('delete', Strings.t(K.delete), true, $r('app.media.ic_delete')));
    this.optionsItems = items;
    this.optionsVisible = true;
  }

  /** F15: export a profile file to a user-chosen location; falls back to copying its path. */
  private async exportProfile(id: string): Promise<void> {
    const item: ProfileItem | undefined = this.state.find(id);
    if (item === undefined) {
      return;
    }
    const text: string = this.state.readProfileText(id);
    if (text === '') {
      this.message = Strings.t(K.noData);
      return;
    }
    const ctx: common.Context | undefined = this.hostContext();
    let saved: boolean = false;
    if (ctx !== undefined) {
      const safe: string = item.name.replace(new RegExp('[\\\\/:*?"<>|\\s]+', 'g'), '_');
      const fileName: string = (safe !== '' ? safe : 'profile') + '.yaml';
      saved = await saveTextFile(ctx, fileName, text);
    }
    if (saved) {
      this.message = Strings.t(K.exportSuccess);
      return;
    }
    // fallback: copy the profile file path so the user can retrieve it manually
    const copied: boolean = await copyToClipboard(item.path);
    this.message = copied ? ('Export unavailable — path copied: ' + item.path) : (Strings.t(K.exportFile) + ' failed');
  }

  private async onOptionPicked(key: string): Promise<void> {
    const id: string = this.optionsProfileId;
    if (key === 'preview') {
      ProfileNav.open('profile_preview', id);
    } else if (key === 'extend') {
      ProfileNav.open('profile_override', id);
    } else if (key === 'custom') {
      if (!ProfileNav.open('custom_profile', id)) {
        this.message = Strings.t(K.serviceComingSoon) + ' (custom_profile)';
      }
    } else if (key === 'copy_url') {
      const item: ProfileItem | undefined = this.state.find(id);
      const url: string = item !== undefined && item.url !== undefined ? item.url : '';
      if (url !== '') {
        const ok: boolean = await copyToClipboard(url);
        this.message = ok ? Strings.t(K.copySuccess) : Strings.t(K.clipboardWriteFailed);
      }
    } else if (key === 'export') {
      await this.exportProfile(id);
    } else if (key === 'delete') {
      this.pendingDeleteId = id;
      this.confirmDeleteVisible = true;
    }
  }

  private async onAddAction(action: string): Promise<void> {
    this.message = '';
    this.busy = true;
    try {
      let outcome: ImportOutcome | null = null;
      if (action === ADD_QR) {
        const ctx: common.Context | undefined = this.hostContext();
        if (ctx !== undefined) {
          outcome = await this.state.importFromQr(ctx);
        }
      } else if (action === ADD_FILE) {
        const ctx: common.Context | undefined = this.hostContext();
        if (ctx !== undefined) {
          outcome = await this.state.importFromFile(ctx);
        }
      } else if (action === ADD_CUSTOM) {
        // D-1: no pre-created stub — the builder creates the profile on first save
        this.busy = false;
        this.sync();
        if (!ProfileNav.open('custom_profile', '')) {
          this.message = Strings.t(K.serviceComingSoon) + ' (custom_profile)';
        }
        return;
      }
      if (outcome !== null && !outcome.ok && outcome.message !== 'cancelled') {
        this.message = outcome.message;
      }
    } catch (err) {
      this.message = err instanceof Error ? err.message : 'import failed';
    }
    this.busy = false;
    this.sync();
  }

  private sortItems(): ProfileCardModel[] {
    return this.cards.slice();
  }

  private applyError(): string {
    return this.store.lastApplyError;
  }

  @Builder
  header() {
    Row({ space: 8 }) {
      Text(Strings.t(K.profiles))
        .fontSize(this.theme.scaled(28))
        .fontWeight(700)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .letterSpacing(-0.4)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.cards.length > 0) {
        HeaderAction({
          symbol: $r('sys.symbol.arrow_up_and_down_square_portrait'),
          label: Strings.t(K.profilesSort),
          tone: 'tonal',
          isEnabled: !this.busy,
          buttonSize: 40,
          onTap: () => {
            this.sortVisible = true;
          }
        })
      }
      HeaderAction({
        symbol: $r('sys.symbol.externaldrive'),
        label: Strings.t(K.resources),
        tone: 'tonal',
        buttonSize: 40,
        onTap: () => {
          ProfileNav.open('profile_resources', '');
        }
      })
      HeaderAction({
        symbol: $r('sys.symbol.plus'),
        label: Strings.t(K.addProfile),
        tone: 'primary',
        buttonSize: 40,
        onTap: () => {
          this.addVisible = true;
        }
      })
    }
    .width('100%')
    .padding({ left: 16, right: 12, top: 12, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  sortSheet() {
    BottomSheet({ visible: $sortVisible, title: Strings.t(K.profilesSort), maxHeightRatio: 0.72 }) {
      Column({ space: 8 }) {
        ForEach(this.cards, (card: ProfileCardModel, index: number) => {
          Row({ space: 8 }) {
            Text((index + 1).toString())
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.outline)
              .fontFamily(this.theme.fontFamily)
              .width(20)
            Text(card.label)
              .fontSize(this.theme.scaled(15))
              .fontWeight(card.selected ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            HeaderAction({
              symbol: $r('sys.symbol.chevron_up'),
              label: Strings.t(K.profilesSort) + ' ' + card.label + ' ↑ ' + index.toString(),
              buttonSize: 36,
              isEnabled: index > 0,
              onTap: () => {
                this.state.moveProfile(card.id, -1);
                this.sync();
              }
            })
            HeaderAction({
              symbol: $r('sys.symbol.chevron_down'),
              label: Strings.t(K.profilesSort) + ' ' + card.label + ' ↓ ' + (index + 2).toString(),
              buttonSize: 36,
              isEnabled: index + 1 < this.cards.length,
              onTap: () => {
                this.state.moveProfile(card.id, 1);
                this.sync();
              }
            })
          }
          .width('100%')
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .borderRadius(12)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .alignItems(VerticalAlign.Center)
        }, (card: ProfileCardModel, index: number) =>
          index.toString() + ':' + card.id + ':' + card.label + ':' + card.selected.toString())
        Row() {
          ActionButton({
            label: Strings.t(K.save),
            variant: 'filled',
            onTap: () => {
              this.sortVisible = false;
            }
          })
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
        .margin({ top: 4 })
      }
      .width('100%')
    }
  }

  @Builder
  list() {
    Scroll() {
      Column({ space: 12 }) {
        if (!this.coreConnected) {
          Text('Core not connected — profiles can be imported and edited locally')
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius(12)
            .backgroundColor(this.theme.colors.surfaceContainer)
        }
        if (this.message !== '') {
          Text(this.message)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius(12)
            .backgroundColor(this.theme.colors.surfaceContainer)
        }
        if (this.applyError() !== '') {
          Text(Strings.t(K.error) + ': ' + this.applyError())
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .borderRadius(12)
            .backgroundColor(this.theme.colors.surfaceContainer)
        }
        ForEach(this.cards, (card: ProfileCardModel) => {
          ProfileCard({
            model: card,
            onApply: () => {
              this.applyProfile(card.id);
            },
            onUpdate: () => {
              this.updateProfile(card.id);
            },
            onEdit: () => {
              ProfileNav.open('profile_edit', card.id);
            },
            onMore: () => {
              this.openOptions(card);
            }
          })
        }, (card: ProfileCardModel) => card.key())

        if (this.cards.length === 0) {
          EmptyState({
            title: Strings.t(K.nullTip, [Strings.t(K.profiles)]),
            description: Strings.t(K.nullProfileDesc),
            actionLabel: Strings.t(K.addProfile),
            icon: $r('app.media.ic_tab_profiles'),
            onAction: () => {
              this.addVisible = true;
            }
          })
        } else {
          Row() {
            ActionButton({
              label: this.busy ? Strings.t(K.updatingProfiles) : Strings.t(K.update),
              variant: 'tonal',
              icon: $r('app.media.ic_reset'),
              isEnabled: !this.busy,
              onTap: () => {
                this.updateAll();
              }
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 8 })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: this.theme.navFloating() ? 108 : 28 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
  }

  build() {
    Stack() {
      Column() {
        this.header()
        this.list()
      }
      .width('100%')
      .height('100%')

      if (this.overlayRoute !== '') {
        RouteHost({
          route: this.overlayRoute,
          param: this.overlayParam,
          onBack: () => {
            this.overlayRoute = '';
            this.overlayParam = '';
            this.sync();
          }
        })
      }

      AddProfileSheet({
        visible: $addVisible,
        onAction: (action: string) => {
          this.onAddAction(action);
        }
      })

      OptionsSheet({
        visible: $optionsVisible,
        title: this.optionsTitle,
        items: this.optionsItems,
        onPick: (key: string) => {
          this.onOptionPicked(key);
        }
      })

      AppDialog({
        show: $confirmDeleteVisible,
        title: Strings.t(K.tip),
        message: Strings.t(K.deleteTip, [Strings.t(K.profile)]),
        confirmText: Strings.t(K.delete),
        cancelText: Strings.t(K.cancel),
        destructive: true,
        onConfirm: () => {
          const id: string = this.pendingDeleteId;
          this.pendingDeleteId = '';
          if (id !== '') {
            this.state.removeProfile(id);
          }
          this.message = '';
          this.sync();
        },
        onCancel: () => {
          this.pendingDeleteId = '';
        }
      })

      this.sortSheet()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
    .onVisibleAreaChange([0], (visible: boolean, ratio: number) => {
      if (this.mounted) {
        this.areaVisible = visible && ratio > 0;
        this.updateVisibility();
      }
    })
  }
}
