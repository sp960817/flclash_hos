/**
 * Tailscale status panel — WS8 port of FlClash v0.9.7
 * `lib/views/config/tailscale_status.dart` (phase prompts, sign-in link,
 * hero) and `lib/views/config/tailscale_devices.dart` (online/offline device
 * lists, exit node chooser, peer details + ping).
 *
 * Driven by MeshState (services/state/MeshState.ets): mesh.status/mesh.watch
 * -> MeshStatus; buttons call mesh.login / mesh.logout / mesh.setExitNode /
 * mesh.ping through MeshApi.
 */
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { MeshState } from '../../services/state/MeshState';
import {
  MeshPeerInfo,
  MeshPingResult,
  TailscaleSettings,
  formatMeshTime,
  meshPeerName,
  sortPeers
} from '../../services/models/MeshModels';
import { trafficText } from '../../services/models/DashboardModels';
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { ListRow } from '../common/ListRow';
import { ActionButton } from '../common/ActionButton';
import { Glyph } from '../common/Glyph';

@Component
export struct TailscaleStatusPanel {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;

  @State revision: number = 0;
  @State coreConnected: boolean = false;
  @State meshEnabled: boolean = false;
  @State state: string = '';
  @State statusName: string = '';
  @State statusError: string = '';
  @State loginState: string = 'idle';
  @State loginUrl: string = '';
  @State loginError: string = '';
  @State exitNodeId: string = '';
  @State own: MeshPeerInfo | null = null;
  @State peers: MeshPeerInfo[] = [];
  @State loginPending: boolean = false;
  @State exiting: boolean = false;
  @State exitPendingLabel: string = '';
  @State applyError: string = '';
  @State applying: boolean = false;
  @State watchError: string = '';
  @State actionError: string = '';
  @State pingBusyAddr: string = '';
  @State showExitPicker: boolean = false;
  @State confirmSignOut: boolean = false;
  @State selectedPeerId: string = '';
  @State pingLabel: string = '';
  @State pingError: string = '';
  @State totalRx: number = 0;
  @State totalTx: number = 0;

  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    MeshState.ensure();
    this.unsub = this.store.subscribe(() => {
      const mesh = this.mesh();
      if (this.revision !== mesh.revision || this.coreConnected !== mesh.coreConnected) {
        this.sync();
      }
    }, ['mesh', 'core']);
    this.sync();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private mesh(): MeshState {
    return MeshState.current();
  }

  private sync(): void {
    const mesh: MeshState = this.mesh();
    this.revision = mesh.revision;
    this.coreConnected = mesh.coreConnected;
    this.meshEnabled = mesh.settings.enable;
    const st = mesh.status;
    this.state = st !== null ? st.state : '';
    this.statusName = st !== null ? st.name : '';
    this.statusError = st !== null && st.error !== undefined ? this.safeMessage(st.error) : '';
    this.loginState = st !== null ? st.login.state : 'idle';
    this.loginUrl = st !== null && st.state === 'needsLogin' && st.login.state === 'ready' &&
      st.login.url !== undefined ? st.login.url : '';
    this.loginError = st !== null && st.login.error !== undefined ? this.safeMessage(st.login.error) : '';
    this.exitNodeId = st !== null ? st.exitNode : '';
    this.own = mesh.ownPeer();
    this.peers = sortPeers(this.own, mesh.peers());
    let rx: number = 0;
    let tx: number = 0;
    for (let i = 0; i < this.peers.length; i++) {
      const peer: MeshPeerInfo = this.peers[i];
      rx += peer.rx;
      tx += peer.tx;
    }
    this.totalRx = rx;
    this.totalTx = tx;
    this.loginPending = mesh.loginPending;
    this.exiting = mesh.exiting;
    this.exitPendingLabel = mesh.exitPendingLabel;
    this.watchError = mesh.watchError;
    this.applyError = mesh.applyError;
    this.applying = mesh.inboundBusy;
    this.actionError = mesh.lastError;
    this.pingBusyAddr = mesh.pingBusyAddr;
    this.syncPing(mesh);
  }

  private safeMessage(message: string): string {
    const key = this.mesh().settings.authKey;
    if ((key !== '' && message.includes(key)) || /tskey-|auth[-_]?key|https?:\/\//i.test(message)) {
      return '';
    }
    return message;
  }

  private syncPing(mesh: MeshState): void {
    this.pingLabel = '';
    this.pingError = '';
    if (this.selectedPeerId === '') {
      return;
    }
    const peer: MeshPeerInfo | null = this.findPeer(this.selectedPeerId);
    if (peer === null || peer.addrs.length === 0) {
      return;
    }
    const addr: string = peer.addrs[0];
    const result: MeshPingResult | null = mesh.pingResult(addr);
    if (result !== null) {
      this.pingLabel = this.pingText(result);
    }
    this.pingError = mesh.pingError(addr);
  }

  private findPeer(id: string): MeshPeerInfo | null {
    for (let i = 0; i < this.peers.length; i++) {
      if (this.peers[i].id === id) {
        return this.peers[i];
      }
    }
    return null;
  }

  private nameOf(peer: MeshPeerInfo): string {
    return meshPeerName(this.own, peer);
  }

  /** `MeshPath` label + latency, as FlClash `_PingItem._label`. */
  private pingText(result: MeshPingResult): string {
    const ms: number = Math.round(result.latencyUs / 1000);
    const msText: string = ms.toString() + ' ms';
    if (result.path === 'direct') {
      return Strings.t(K.direct) + ' ' + msText;
    }
    if (result.path === 'peer') {
      return Strings.t(K.pingViaPeer, [result.via]) + ' ' + msText;
    }
    return Strings.t(K.pingRelayed, [result.via]) + ' ' + msText;
  }

  private isExitPeer(peer: MeshPeerInfo): boolean {
    return peer.id === this.exitNodeId;
  }

  /** Peers that offer themselves as an exit node and are online (FlClash filter). */
  private exitCandidates(): MeshPeerInfo[] {
    const out: MeshPeerInfo[] = [];
    for (let i = 0; i < this.peers.length; i++) {
      const p: MeshPeerInfo = this.peers[i];
      if (p.exitOption && p.online && p.addrs.length > 0) {
        out.push(p);
      }
    }
    return out;
  }

  private exitLabel(): string {
    if (this.exiting) {
      const target: string = this.exitPendingLabel === '' ? Strings.t(K.tailnetNoExit) : this.exitPendingLabel;
      return Strings.t(K.tailnetSwitching, [target]);
    }
    if (this.exitNodeId === '') {
      return Strings.t(K.tailnetNoExit);
    }
    for (let i = 0; i < this.peers.length; i++) {
      if (this.peers[i].id === this.exitNodeId) {
        return this.nameOf(this.peers[i]);
      }
    }
    return Strings.t(K.tailnetUnavailable);
  }

  private exitCandidateLabel(peer: MeshPeerInfo): string {
    const name: string = this.nameOf(peer);
    let duplicate: boolean = false;
    const candidates: MeshPeerInfo[] = this.exitCandidates();
    for (let i = 0; i < candidates.length; i++) {
      if (candidates[i].id !== peer.id && this.nameOf(candidates[i]) === name) {
        duplicate = true;
        break;
      }
    }
    return duplicate ? name + ' (' + peer.addrs[0] + ')' : name;
  }

  private badgeOf(peer: MeshPeerInfo): string {
    if (this.isExitPeer(peer)) {
      return Strings.t(K.tailnetCurrentExit);
    }
    if (peer.exitOption) {
      return Strings.t(K.tailnetExitOption);
    }
    if (peer.routes.length > 0) {
      return Strings.t(K.tailnetRouteCount, [peer.routes.length]);
    }
    return '';
  }

  private onlinePeers(): MeshPeerInfo[] {
    const out: MeshPeerInfo[] = [];
    for (let i = 0; i < this.peers.length; i++) {
      if (this.peers[i].online) {
        out.push(this.peers[i]);
      }
    }
    return out;
  }

  private offlinePeers(): MeshPeerInfo[] {
    const out: MeshPeerInfo[] = [];
    for (let i = 0; i < this.peers.length; i++) {
      if (!this.peers[i].online) {
        out.push(this.peers[i]);
      }
    }
    return out;
  }

  // ---- actions ------------------------------------------------------------

  private enableMesh(): void {
    const next: TailscaleSettings = this.mesh().settings.copy();
    next.enable = true;
    this.mesh().setSettings(next);
  }

  private copyText(text: string): void {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setDataSync(data);
      this.toast(Strings.t(K.copyLink));
    } catch (err) {
      this.toast(Strings.t(K.failedItem, [Strings.t(K.copy), Strings.t(K.error)]));
    }
  }

  private openUrl(url: string): void {
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return;
    }
    try {
      const host: common.Context | undefined = this.getUIContext().getHostContext();
      if (host === undefined) {
        return;
      }
      const ctx: common.UIAbilityContext = host as common.UIAbilityContext;
      ctx.startAbility({ action: 'ohos.want.action.viewData', uri: url }).catch(() => {
        this.toast(Strings.t(K.failedItem, [Strings.t(K.go), Strings.t(K.error)]));
      });
    } catch (err) {
      this.toast(Strings.t(K.failedItem, [Strings.t(K.go), Strings.t(K.error)]));
    }
  }

  private trimmedDns(peer: MeshPeerInfo): string {
    return peer.dnsName.endsWith('.')
      ? peer.dnsName.substring(0, peer.dnsName.length - 1) : peer.dnsName;
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message, duration: 1600 });
    } catch (err) {
      // no UI context (previews)
    }
  }

  private selectExit(addr: string, label: string): void {
    this.showExitPicker = false;
    this.mesh().selectExitNode(addr, label);
  }

  private togglePeer(peer: MeshPeerInfo): void {
    if (this.selectedPeerId === peer.id) {
      this.selectedPeerId = '';
    } else {
      this.selectedPeerId = peer.id;
    }
    this.sync();
  }

  private pingSelected(): void {
    const peer: MeshPeerInfo | null = this.findPeer(this.selectedPeerId);
    if (peer === null || peer.addrs.length === 0) {
      return;
    }
    this.mesh().pingPeer(peer.addrs[0]);
  }

  // ---- builders -----------------------------------------------------------

  private trailCount(phase: string): number {
    if (phase === 'connected') {
      return 5;
    }
    if (phase === 'needsApproval') {
      return 4;
    }
    if (phase === 'needsLogin') {
      return 3;
    }
    if (phase === 'connecting' || phase === 'failed') {
      return 2;
    }
    return 0;
  }

  private dotColor(phase: string, index: number): string {
    if (index < this.trailCount(phase)) {
      return this.theme.colors.primary;
    }
    return this.theme.colors.outlineVariant;
  }

  private badgeTint(phase: string): string {
    if (phase === 'connected') {
      return this.theme.colors.success;
    }
    if (phase === 'failed') {
      return this.theme.colors.error;
    }
    if (phase === 'needsLogin' || phase === 'needsApproval') {
      return this.theme.colors.warning;
    }
    return this.theme.colors.onSurfaceVariant;
  }

  private badgeGlyph(phase: string): Resource {
    if (phase === 'needsLogin' || phase === 'needsApproval') {
      return $r('app.media.ic_tools_access');
    }
    if (phase === 'failed') {
      return $r('app.media.ic_close');
    }
    if (phase === 'connected') {
      return $r('app.media.ic_check');
    }
    return $r('app.media.ic_tools_tailscale');
  }

  private ownPrimaryAddr(): string {
    const own: MeshPeerInfo | null = this.own;
    if (own === null || own.addrs.length === 0) {
      return '';
    }
    return own.addrs[0];
  }

  @Builder
  computerTile(active: boolean) {
    Column({ space: 4 }) {
      Row()
        .width(52)
        .height(33)
        .borderRadius(8)
        .backgroundColor(active ? this.theme.colors.primaryContainer : this.theme.colors.surfaceContainer)
        .border({ width: 3, color: active ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurfaceVariant })
      Row()
        .width(22)
        .height(3)
        .borderRadius(2)
        .backgroundColor(active ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurfaceVariant)
    }
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  smallComputer(tint: string) {
    Column({ space: 2 }) {
      Row()
        .width(20)
        .height(13)
        .borderRadius(4)
        .border({ width: 2, color: tint })
      Row()
        .width(9)
        .height(2)
        .borderRadius(1)
        .backgroundColor(tint)
    }
    .width(24)
    .alignItems(HorizontalAlign.Center)
  }

  /** FlClash TailnetScene: two computers, the trail dots, and the phase badge. */
  @Builder
  tailnetScene(phase: string) {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Row({ space: 8 }) {
        this.computerTile(phase !== 'off')
        Row({ space: 4 }) {
          Circle().width(7).height(7).fill(this.dotColor(phase, 0))
          Circle().width(7).height(7).fill(this.dotColor(phase, 1))
          Circle().width(7).height(7).fill(this.dotColor(phase, 2))
          Circle().width(7).height(7).fill(this.dotColor(phase, 3))
          Circle().width(7).height(7).fill(this.dotColor(phase, 4))
        }
        .alignItems(VerticalAlign.Center)
        .margin({ bottom: 7 })
        this.computerTile(phase !== 'off')
      }
      .padding({ right: 8, bottom: 8 })
      .alignItems(VerticalAlign.Bottom)

      if (phase !== 'idle') {
        Stack({ alignContent: Alignment.Center }) {
          Circle().width(34).height(34).fill(this.theme.colors.surface)
          if (phase === 'connected') {
            Circle().width(18).height(18).fill(this.theme.colors.success)
          } else {
            Glyph({ icon: this.badgeGlyph(phase), iconSize: 22, tint: this.badgeTint(phase) })
          }
        }
      }
    }
    .width(200)
    .height(82)
  }

  @Builder
  promptBlock(phase: string, title: string, description: string) {
    Column({ space: 10 }) {
      this.tailnetScene(phase)
      Text(title)
        .fontSize(this.theme.scaled(18))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .textAlign(TextAlign.Center)
      if (description !== '') {
        Text(description)
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 24, bottom: 16 })
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  errorBanner() {
    if (this.actionError !== '') {
      Card({ fill: 'container', inset: 12 }) {
        Row({ space: 8 }) {
          Text(this.actionError)
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.error)
            .fontFamily(this.theme.fontFamily)
            .layoutWeight(1)
          Text(Strings.t(K.clearText))
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.primary)
            .fontFamily(this.theme.fontFamily)
            .onClick(() => {
              this.mesh().dismissError();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
    }
  }

  @Builder
  loginBlock() {
    Column({ space: 10 }) {
      this.promptBlock(
        this.loginState === 'failed' ? 'failed' : 'needsLogin',
        this.loginState === 'failed' ? Strings.t(K.tailnetLoginFailed) : Strings.t(K.needsSignIn),
        this.loginState === 'failed'
          ? (this.loginError !== '' ? this.loginError : Strings.t(K.tailnetSignInDesc))
          : (this.loginPending
            ? Strings.t(K.tailnetSignInPending)
            : Strings.t(K.tailnetSignInDesc))
      )
      if (this.loginPending) {
        LoadingProgress().width(28).height(28)
      } else {
        Row() {
          ActionButton({
            label: this.loginState === 'failed' || this.actionError !== '' ? Strings.t(K.retry) :
              (this.loginUrl === '' ? Strings.t(K.signIn) : Strings.t(K.tailnetNewLink)),
            variant: 'tonal',
            onTap: () => {
              this.mesh().signIn();
            }
          })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
      }
      if (this.loginUrl !== '') {
        Card({ fill: 'container', inset: 12 }) {
          Column({ space: 6 }) {
            Text(this.loginUrl)
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Row({ space: 8 }) {
              ActionButton({
                label: Strings.t(K.go),
                variant: 'tonal',
                onTap: () => {
                  this.openUrl(this.loginUrl);
                }
              })
              ActionButton({
                label: Strings.t(K.copyLink),
                variant: 'text',
                onTap: () => {
                  this.copyText(this.loginUrl);
                }
              })
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }
    }
    .width('100%')
  }

  @Builder
  heroChip(label: string, emphasized: boolean) {
    Text(label)
      .fontSize(this.theme.scaled(12))
      .fontWeight(emphasized ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(emphasized ? this.theme.colors.onSurface : this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .padding({ left: 10, right: 10, top: 4, bottom: 4 })
      .borderRadius(12)
      .backgroundColor(this.theme.colors.surfaceContainer)
  }

  @Builder
  figureTile(label: string, value: string, dot: string) {
    Column({ space: 4 }) {
      Row({ space: 5 }) {
        Circle().width(7).height(7).fill(dot)
        Text(label)
          .fontSize(this.theme.scaled(12))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
      }
      .alignItems(VerticalAlign.Center)
      Text(value)
        .fontSize(this.theme.scaled(17))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .padding(10)
    .borderRadius(14)
    .backgroundColor(this.theme.colors.surfaceContainer)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  heroCard() {
    Card({ inset: 16 }) {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(Strings.t(K.tailnetConnectedTitle))
              .fontSize(this.theme.scaled(20))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
            if (this.statusName !== '') {
              Text(this.statusName)
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          this.tailnetScene('connected')
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row({ space: 8 }) {
          if (this.ownPrimaryAddr() !== '') {
            this.heroChip(Strings.t(K.thisDeviceAddress, [this.ownPrimaryAddr()]), true)
          }
          this.heroChip(meshOnlineCountText(this.peers.length, this.onlinePeers().length), false)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row({ space: 10 }) {
          this.figureTile(Strings.t(K.tailnetReceive),
            this.peers.length === 0 ? '—' : trafficText(this.totalRx), this.theme.colors.primary)
          this.figureTile(Strings.t(K.tailnetSend),
            this.peers.length === 0 ? '—' : trafficText(this.totalTx), this.theme.colors.success)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  private canPickExit(): boolean {
    return this.exiting ? false : (this.exitCandidates().length > 0 || this.exitNodeId !== '');
  }

  @Builder
  exitSection() {
    SectionHeader({ title: Strings.t(K.exitNode), caption: Strings.t(K.meshExitNodeNote) })
    Card() {
      Column() {
        ListRow({
          title: Strings.t(K.exitNode),
          subtitle: this.exiting ? this.exitLabel() : '',
          value: this.exiting ? '' : (this.canPickExit() ? this.exitLabel() : Strings.t(K.tailnetNoCandidates)),
          showChevron: this.canPickExit(),
          icon: $r('app.media.ic_reset'),
          onTap: () => {
            if (this.canPickExit()) {
              this.showExitPicker = !this.showExitPicker;
            }
          }
        })
        if (this.showExitPicker) {
          Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
          this.exitOptionRow('', Strings.t(K.tailnetNoExit), this.exitNodeId === '')
          ForEach(this.exitCandidates(), (peer: MeshPeerInfo) => {
            this.exitOptionRow(peer.addrs[0], this.exitCandidateLabel(peer), this.isExitPeer(peer))
          }, (peer: MeshPeerInfo) => peer.id)
        }
      }
      .width('100%')
    }
  }

  @Builder
  exitOptionRow(addr: string, label: string, selected: boolean) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(this.theme.scaled(15))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
      if (selected) {
        Glyph({ icon: $r('app.media.ic_check'), iconSize: 18, tint: this.theme.colors.primary })
      }
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 12, bottom: 12 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.selectExit(addr, addr === '' ? '' : label);
    })
  }

  @Builder
  ownSection() {
    if (this.own !== null) {
      SectionHeader({ title: Strings.t(K.tailnetThisDevice) })
      Card() {
        Column({ space: 6 }) {
          if (this.own !== null && this.nameOf(this.own as MeshPeerInfo) !== '') {
            this.infoRow(Strings.t(K.deviceName), this.nameOf(this.own as MeshPeerInfo))
          }
          if (this.own !== null) {
            ForEach((this.own as MeshPeerInfo).addrs, (addr: string) => {
              this.infoRow(addr.indexOf(':') >= 0 ? 'IPv6' : 'IPv4', addr)
            }, (addr: string) => addr)
            if ((this.own as MeshPeerInfo).os !== '') {
              this.infoRow(Strings.t(K.system), (this.own as MeshPeerInfo).os)
            }
          }
        }
        .width('100%')
      }
    }
  }

  @Builder
  infoRow(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(this.theme.scaled(14))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('34%')
      Text(value)
        .fontSize(this.theme.scaled(14))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ top: 4, bottom: 4 })
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  peerRow(peer: MeshPeerInfo) {
    Column() {
      Row({ space: 10 }) {
        this.smallComputer(this.theme.colors.onSurfaceVariant)
        Column({ space: 2 }) {
          Text(this.nameOf(peer))
            .fontSize(this.theme.scaled(15))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (peer.addrs.length > 0) {
            Text(peer.addrs[0])
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (this.badgeOf(peer) !== '') {
          Text(this.badgeOf(peer))
            .fontSize(this.theme.scaled(11))
            .fontColor(this.isExitPeer(peer) ? this.theme.colors.success : this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(10)
            .backgroundColor(this.theme.colors.surfaceContainer)
        }
        Glyph({
          icon: $r('app.media.ic_chevron_right'),
          iconSize: 18,
          tint: this.theme.colors.outline
        })
      }
      .width('100%')
      .padding({ left: 4, right: 4, top: 12, bottom: 12 })
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.togglePeer(peer);
      })

      if (this.selectedPeerId === peer.id) {
        this.peerDetail(peer)
      }
    }
    .width('100%')
  }

  @Builder
  peerDetail(peer: MeshPeerInfo) {
    Column({ space: 4 }) {
      Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
      this.infoRow(Strings.t(K.deviceName), this.nameOf(peer))
      if (peer.exitOption || this.isExitPeer(peer)) {
        this.infoRow(Strings.t(K.exitNode),
          this.isExitPeer(peer) ? Strings.t(K.tailnetCurrentExit) : Strings.t(K.tailnetExitOption))
      }
      ForEach(peer.addrs, (addr: string) => {
        this.infoRow(Strings.t(K.address), addr)
      }, (addr: string) => addr)
      if (peer.dnsName !== '') {
        this.infoRow(Strings.t(K.domain), this.trimmedDns(peer))
      }
      if (peer.os !== '') {
        this.infoRow(Strings.t(K.system), peer.os)
      }
      if (peer.routes.length > 0) {
        this.infoRow(Strings.t(K.subnetRoutes), peer.routes.join('\n'))
      }
      if (!peer.online && peer.lastSeen > 0) {
        this.infoRow(Strings.t(K.status), Strings.t(K.lastSeenAt, [formatMeshTime(peer.lastSeen)]))
      }
      if (peer.keyExpiry > 0) {
        this.infoRow(Strings.t(K.keyExpiry), formatMeshTime(peer.keyExpiry))
      }
      if (peer.online && peer.addrs.length > 0) {
        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text(Strings.t(K.ping))
              .fontSize(this.theme.scaled(16))
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
            if (this.pingLabel !== '') {
              Text(this.pingLabel)
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
            }
            if (this.pingError !== '') {
              Text(this.pingError)
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.error)
                .fontFamily(this.theme.fontFamily)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if (this.pingBusyAddr === peer.addrs[0]) {
            LoadingProgress().width(20).height(20)
          } else {
            Glyph({ icon: $r('app.media.ic_tools_tailscale'), iconSize: 22, tint: this.theme.colors.primary })
          }
        }
        .width('100%')
        .padding({ left: 4, right: 4, top: 12, bottom: 12 })
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          if (this.pingBusyAddr !== peer.addrs[0]) {
            this.pingSelected();
          }
        })
      }
    }
    .width('100%')
  }

  @Builder
  devicesSection() {
    if (this.peers.length === 0) {
      SectionHeader({ title: Strings.t(K.meshDevices) })
      Card() {
        Text(Strings.t(K.tailnetEmpty))
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .padding({ top: 8, bottom: 8 })
      }
    } else {
      if (this.onlinePeers().length > 0) {
        SectionHeader({
          title: Strings.t(K.onlineDevices, [this.onlinePeers().length]),
          inset: 4
        })
        Card() {
          Column() {
            ForEach(this.onlinePeers(), (peer: MeshPeerInfo) => {
              this.peerRow(peer)
            }, (peer: MeshPeerInfo) => 'on-' + peer.id)
          }
          .width('100%')
        }
      }
      if (this.offlinePeers().length > 0) {
        SectionHeader({
          title: Strings.t(K.offlineDevices, [this.offlinePeers().length]),
          inset: 4
        })
        Card() {
          Column() {
            ForEach(this.offlinePeers(), (peer: MeshPeerInfo) => {
              this.peerRow(peer)
            }, (peer: MeshPeerInfo) => 'off-' + peer.id)
          }
          .width('100%')
        }
      }
    }
  }

  @Builder
  signOutSection() {
    if (this.state === 'running') {
      Card() {
        Column() {
          if (!this.confirmSignOut) {
            ListRow({
              title: Strings.t(K.signOut),
              destructive: true,
              showChevron: false,
              onTap: () => {
                this.confirmSignOut = true;
              }
            })
          } else {
            Column({ space: 8 }) {
              Text(Strings.t(K.signOutTailscaleTip))
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
              if (this.mesh().settings.authKey !== '' && !this.mesh().settings.ephemeral) {
                Text(Strings.t(K.signOutAuthKeyTip))
                  .fontSize(this.theme.scaled(13))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
              }
              Row({ space: 8 }) {
                ActionButton({
                  label: Strings.t(K.cancel),
                  variant: 'text',
                  onTap: () => {
                    this.confirmSignOut = false;
                  }
                })
                ActionButton({
                  label: Strings.t(K.signOut),
                  variant: 'destructive',
                  onTap: () => {
                    this.confirmSignOut = false;
                    this.mesh().signOut();
                  }
                })
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ left: 4, right: 4, top: 8, bottom: 8 })
          }
        }
        .width('100%')
      }
    }
  }

  build() {
    Column({ space: 2 }) {
      this.errorBanner()
      if (this.watchError !== '' && this.state !== '' && !this.applying && this.applyError === '') {
        ListRow({
          title: this.watchError,
          value: Strings.t(K.retry),
          onTap: () => {
            this.mesh().refresh();
          }
        })
      }

      if (!this.coreConnected) {
        this.promptBlock('idle', Strings.t(K.tailnetWaiting), Strings.t(K.tailnetStartHint))
      } else if (this.applying) {
        this.promptBlock('connecting', Strings.t(K.connecting), Strings.t(K.tailscale))
      } else if (this.applyError !== '') {
        this.promptBlock('failed', this.applyError, Strings.t(K.tailscale))
        ActionButton({
          label: Strings.t(K.retry),
          variant: 'tonal',
          onTap: () => {
            this.mesh().applySettings();
          }
        })
      } else if (!this.meshEnabled) {
        this.promptBlock('off', Strings.t(K.tailnetOff), Strings.t(K.tailnetEnableHint))
        Row() {
          ActionButton({
            label: Strings.t(K.enableTailscale),
            variant: 'tonal',
            onTap: () => {
              this.enableMesh();
            }
          })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ bottom: 8 })
      } else if (this.watchError !== '' && this.state === '') {
        this.promptBlock('failed', Strings.t(K.tailnetWatchFailed), Strings.t(K.tailnetRetryHint))
        Row() {
          ActionButton({
            label: Strings.t(K.retry),
            variant: 'tonal',
            onTap: () => {
              this.mesh().refresh();
            }
          })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ bottom: 8 })
      } else if (this.state === '' || this.state === 'stopped') {
        this.promptBlock('idle', Strings.t(K.disconnected), Strings.t(K.tailnetRetryHint))
        Row() {
          ActionButton({
            label: Strings.t(K.retry),
            variant: 'tonal',
            onTap: () => {
              this.mesh().refresh();
            }
          })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ bottom: 8 })
      } else if (this.state === 'needsLogin') {
        this.loginBlock()
      } else if (this.state === 'needsApproval') {
        this.promptBlock(
          'needsApproval',
          Strings.t(K.tailnetApprovalTitle),
          (this.statusName !== '' ? this.statusName + '\n' : '') + Strings.t(K.tailnetApprovalDesc)
        )
      } else if (this.state === 'failed') {
        this.promptBlock(
          'failed',
          Strings.t(K.tailnetFailedTitle),
          this.statusError !== '' ? this.statusError : Strings.t(K.tailnetFailureHint)
        )
      } else if (this.state === 'starting') {
        this.promptBlock('connecting', Strings.t(K.tailnetConnectingTitle), Strings.t(K.tailnetConnectingDesc))
      } else {
        this.heroCard()
        this.exitSection()
        this.ownSection()
        this.devicesSection()
      }
      if (!this.applying && this.applyError === '') {
        this.signOutSection()
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

function meshOnlineCountText(total: number, online: number): string {
  return Strings.t(K.onlineOfTotal, [online, total]);
}
