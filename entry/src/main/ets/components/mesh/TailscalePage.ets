/**
 * Tailscale settings page — WS8 port of FlClash v0.9.7
 * `lib/views/config/tailscale.dart` + `tailscale_inbound.dart`:
 *   enable toggle, status row (opens the status panel), device name (hostname),
 *   ephemeral device, accept subnet routes, allow LAN access with an exit node,
 *   inbound TCP/UDP ports (sent as config.apply `tailscaleInbound`),
 *   sign-in section (auth key, control server).
 *
 * Values persist in SettingsStore (`tailscale.*`, TailscaleSettings). The
 * `mesh.tailscale` profile block is `TailscaleSettings.toCoreParams()` (same
 * fields as FlClash `Tailscale.coreJson()`); the inbound table is applied to
 * the core directly through MeshApi.applyTailscaleInbound (config.apply).
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { ProfileItem } from '../../services/Models';
import { MeshState } from '../../services/state/MeshState';
import {
  TailscaleSettings,
  dialerTargets,
  formatPortList,
  isValidControlUrl,
  isValidHostname,
  parsePortList
} from '../../services/models/MeshModels';
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { SwitchRow } from '../common/SwitchRow';
import { FormRow } from '../common/FormRow';
import { ListRow } from '../common/ListRow';
import { ActionButton } from '../common/ActionButton';
import { Glyph } from '../common/Glyph';
import { TailscaleStatusPanel } from './TailscaleStatusPanel';

@Component
export struct TailscalePage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;

  @State profileId: string = '';
  @State profileName: string = '';
  @State dialer: string = '';
  @State choosing: boolean = false;
  @State query: string = '';
  @State groupNames: string[] = [];
  @State nodeNames: string[] = [];
  @State limit: number = 40;
  @State loadingTargets: boolean = false;
  private targetRequest: number = 0;
  @State revision: number = 0;
  @State enable: boolean = false;
  @State hostname: string = '';
  @State identityDirty: boolean = false;
  @State applyError: string = '';
  @State authKey: string = '';
  @State controlUrl: string = '';
  @State ephemeral: boolean = false;
  @State acceptRoutes: boolean = false;
  @State exitNodeAllowLanAccess: boolean = false;
  @State tcpText: string = '';
  @State udpText: string = '';
  @State tcpError: string = '';
  @State udpError: string = '';
  @State tcpDirty: boolean = false;
  @State udpDirty: boolean = false;
  @State inboundBusy: boolean = false;
  @State showStatus: boolean = false;
  @State phaseLabel: string = '';
  @State tunEnabled: boolean = true;
  @State actionError: string = '';

  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    MeshState.ensure();
    this.unsub = this.store.subscribe(() => {
      this.sync();
    }, ['mesh', 'core']);
    this.sync();
  }

  aboutToDisappear(): void {
    this.targetRequest++;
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
    const s: TailscaleSettings = mesh.settings;
    const profile = this.store.profiles.find((item: ProfileItem) => item.id === this.store.selectedProfileId);
    const id = profile === undefined ? '' : profile.id;
    if (this.profileId !== id) {
      this.targetRequest++;
      this.choosing = false;
      this.profileId = id;
      this.groupNames = [];
      this.nodeNames = [];
    }
    this.profileName = profile === undefined ? '' : profile.name;
    this.dialer = TailscaleSettings.dialer(id);
    this.revision = mesh.revision;
    this.enable = s.enable;
    if (!this.identityDirty) {
      this.hostname = s.hostname;
      this.authKey = s.authKey;
      this.controlUrl = s.controlUrl;
    }
    this.applyError = mesh.applyError;
    this.ephemeral = s.ephemeral;
    this.acceptRoutes = s.acceptRoutes;
    this.exitNodeAllowLanAccess = s.exitNodeAllowLanAccess;
    if (!this.tcpDirty) {
      this.tcpText = formatPortList(s.inboundTcp);
    }
    if (!this.udpDirty) {
      this.udpText = formatPortList(s.inboundUdp);
    }
    this.inboundBusy = mesh.inboundBusy;
    this.actionError = mesh.lastError;
    this.phaseLabel = this.labelOf(mesh);
    this.tunEnabled = this.store.settings.tunEnabled;
  }

  /** FlClash TailnetPhase.label over the live MeshStatus. */
  private labelOf(mesh: MeshState): string {
    if (!mesh.settings.enable) {
      return Strings.t(K.tailnetOff);
    }
    if (!mesh.coreConnected) {
      return Strings.t(K.tailnetIdle);
    }
    if (mesh.inboundBusy) {
      return Strings.t(K.connecting);
    }
    if (mesh.watchError !== '' || mesh.applyError !== '') {
      return Strings.t(K.tailnetFailed);
    }
    const st = mesh.status;
    if (st === null) {
      return Strings.t(K.tailnetIdle);
    }
    if (st.state === 'running') {
      return Strings.t(K.connected);
    }
    if (st.state === 'needsLogin') {
      return Strings.t(K.needsSignIn);
    }
    if (st.state === 'needsApproval') {
      return Strings.t(K.needsApproval);
    }
    if (st.state === 'failed') {
      return Strings.t(K.tailnetFailed);
    }
    if (st.state === 'starting') {
      return Strings.t(K.connecting);
    }
    return Strings.t(K.tailnetIdle);
  }

  private applyEdit(edit: (s: TailscaleSettings) => void): void {
    const next: TailscaleSettings = this.mesh().settings.copy();
    edit(next);
    this.mesh().setSettings(next);
  }

  private identityValid(): boolean {
    return isValidHostname(this.hostname) && isValidControlUrl(this.controlUrl);
  }

  @Builder
  saveIdentityButton() {
    if (this.identityDirty) {
      Row() {
        ActionButton({
          label: Strings.t(K.save),
          variant: 'tonal',
          isEnabled: this.identityValid() && !this.inboundBusy,
          onTap: () => {
            this.identityDirty = false;
            this.applyEdit((s: TailscaleSettings) => {
              s.hostname = this.hostname.trim();
              s.authKey = this.authKey.trim();
              s.controlUrl = this.controlUrl.trim();
            });
            this.sync();
          }
        })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
    }
  }

  private hostnameHint(): string {
    if (this.hostname.trim() !== '' && !isValidHostname(this.hostname)) {
      return Strings.t(K.invalidHostContent);
    }
    return Strings.t(K.optional);
  }

  private controlUrlHint(): string {
    if (this.controlUrl.trim() !== '' && !isValidControlUrl(this.controlUrl)) {
      return Strings.t(K.urlTip, [Strings.t(K.controlServer)]);
    }
    return Strings.t(K.optionalUsesOfficialControl);
  }

  private inboundChanged(): boolean {
    const s: TailscaleSettings = this.mesh().settings;
    return this.tcpText !== formatPortList(s.inboundTcp) || this.udpText !== formatPortList(s.inboundUdp);
  }

  private inboundValid(): boolean {
    const tcp: number[] | null = parsePortList(this.tcpText);
    const udp: number[] | null = parsePortList(this.udpText);
    return tcp !== null && udp !== null && !(tcp !== null && tcp.indexOf(1) >= 0);
  }

  private onTcpChange(text: string): void {
    this.tcpText = text;
    this.tcpDirty = true;
    this.tcpError = this.portError(text, false);
  }

  private onUdpChange(text: string): void {
    this.udpText = text;
    this.udpDirty = true;
    this.udpError = this.portError(text, true);
  }

  private portError(text: string, udp: boolean): string {
    const ports: number[] | null = parsePortList(text);
    if (ports === null) {
      return Strings.t(K.tailnetInboundPortInvalid);
    }
    if (!udp && ports.indexOf(1) >= 0) {
      return Strings.t(K.tailnetInboundTcpReserved);
    }
    return '';
  }

  private saveInbound(): void {
    const tcp: number[] | null = parsePortList(this.tcpText);
    const udp: number[] | null = parsePortList(this.udpText);
    this.tcpError = this.portError(this.tcpText, false);
    this.udpError = this.portError(this.udpText, true);
    if (tcp === null || udp === null || this.tcpError !== '' || this.udpError !== '') {
      return;
    }
    const next: TailscaleSettings = this.mesh().settings.copy();
    next.inboundTcp = tcp;
    next.inboundUdp = udp;
    this.tcpDirty = false;
    this.udpDirty = false;
    this.mesh().setSettings(next);
  }

  private async loadTargets(): Promise<void> {
    const request = ++this.targetRequest;
    this.loadingTargets = true;
    this.query = '';
    this.limit = 40;
    this.groupNames = [];
    this.nodeNames = [];
    const targets = await this.store.core.proxyGroups();
    if (request !== this.targetRequest || !this.choosing) {
      return;
    }
    const source = targets.groups.length + targets.nodes.length > 0 ? targets : this.store.proxyState;
    this.groupNames = dialerTargets(source, true);
    this.nodeNames = dialerTargets(source, false);
    this.loadingTargets = false;
  }

  private matches(names: string[]): string[] {
    const query = this.query.trim().toLowerCase();
    return names.filter((name: string) => name.toLowerCase().includes(query));
  }

  @Builder
  dialerOption(id: string, name: string) {
    ListRow({
      title: name === '' ? Strings.t(K.direct) : name,
      value: name === this.dialer ? '✓' : '',
      showChevron: false,
      onTap: () => {
        this.choosing = false;
        if (name !== this.dialer || this.applyError !== '') {
          this.mesh().setDialer(id, name);
        }
      }
    })
  }

  private statusColor(): string {
    if (this.applyError !== '' || this.mesh().watchError !== '' ||
      this.phaseLabel === Strings.t(K.tailnetFailed)) {
      return this.theme.colors.error;
    }
    if (this.phaseLabel === Strings.t(K.needsSignIn) || this.phaseLabel === Strings.t(K.needsApproval)) {
      return this.theme.colors.warning;
    }
    return this.theme.colors.onSurfaceVariant;
  }

  @Builder
  computerGlyph(color: string, fill: string) {
    Column({ space: 2 }) {
      Row()
        .width(22)
        .height(15)
        .borderRadius(4)
        .backgroundColor(fill)
        .border({ width: 2, color: color })
      Row()
        .width(9)
        .height(2)
        .borderRadius(1)
        .backgroundColor(color)
    }
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  enableRow() {
    Row({ space: 12 }) {
      this.computerGlyph(this.enable ? this.theme.colors.onPrimaryContainer : this.theme.colors.onSurface,
        this.enable ? this.theme.colors.primaryContainer : this.theme.colors.surfaceContainer)
      Text(Strings.t(K.enableTailscale))
        .fontSize(this.theme.scaled(16))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.enable })
        .selectedColor(this.theme.colors.primary)
        .switchPointColor(this.theme.colors.onPrimary)
        .onChange((value: boolean) => {
          if (value !== this.enable) {
            this.applyEdit((s: TailscaleSettings) => {
              s.enable = value;
            });
          }
        })
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  statusRow() {
    Row({ space: 12 }) {
      Text(Strings.t(K.status))
        .fontSize(this.theme.scaled(16))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
      Text(this.phaseLabel)
        .fontSize(this.theme.scaled(14))
        .fontColor(this.statusColor())
        .fontFamily(this.theme.fontFamily)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: '55%' })
      Glyph({ icon: $r('app.media.ic_chevron_right'), iconSize: 20, tint: this.theme.colors.outline })
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 12, bottom: 12 })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.showStatus = true;
      this.mesh().refresh();
    })
  }

  @Builder
  dialerSection() {
    SectionHeader({
      title: Strings.t(K.tailnetProxy),
      caption: this.profileId === '' ? Strings.t(K.tailnetProxyNoProfile) :
        Strings.t(K.tailnetProxyNote, [this.profileName])
    })
    Card() {
      Column() {
        ListRow({
          title: Strings.t(K.tailnetProxy),
          value: this.choosing ? Strings.t(K.cancel) : (this.dialer === '' ? Strings.t(K.direct) : this.dialer),
          disabled: this.profileId === '' || this.inboundBusy,
          showChevron: !this.choosing,
          onTap: () => {
            this.choosing = !this.choosing;
            if (this.choosing) {
              this.loadTargets();
            }
          }
        })
        if (this.choosing) {
          this.dialerOption(this.profileId, '')
          if (this.loadingTargets) {
            LoadingProgress().width(28).height(28)
          } else if (this.groupNames.length + this.nodeNames.length === 0) {
            ListRow({
              title: Strings.t(K.tailnetUnavailable),
              value: Strings.t(K.retry),
              onTap: () => { this.loadTargets(); }
            })
          } else {
            FormRow({
              label: Strings.t(K.search),
              text: this.query,
              onTextChange: (text: string) => {
                this.query = text;
                this.limit = 40;
              }
            })
            SectionHeader({ title: Strings.t(K.proxyGroup) })
            ForEach(this.matches(this.groupNames).slice(0, this.limit), (name: string) => {
              this.dialerOption(this.profileId, name)
            }, (name: string) => this.profileId + ':group:' + name)
            SectionHeader({ title: Strings.t(K.proxies) })
            ForEach(this.matches(this.nodeNames).slice(0, this.limit), (name: string) => {
              this.dialerOption(this.profileId, name)
            }, (name: string) => this.profileId + ':node:' + name)
            if (this.matches(this.groupNames).length > this.limit || this.matches(this.nodeNames).length > this.limit) {
              ActionButton({
                label: Strings.t(K.more),
                variant: 'text',
                onTap: () => { this.limit += 40; }
              })
            }
          }
        }
      }
      .width('100%')
    }
  }

  @Builder
  statusViewHeader() {
    Row({ space: 6 }) {
      Row() {
        Glyph({ icon: $r('app.media.ic_arrow_back'), iconSize: 22, tint: this.theme.colors.onSurface })
      }
      .width(40)
      .height(40)
      .justifyContent(FlexAlign.Center)
      .borderRadius(20)
      .onClick(() => {
        this.showStatus = false;
      })

      Text(Strings.t(K.tailscale))
        .fontSize(this.theme.scaled(17))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ top: 2, bottom: 2 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Scroll() {
      Column() {
        if (this.showStatus) {
          this.statusViewHeader()
          TailscaleStatusPanel()
        } else {
          if (this.applyError !== '') {
            ListRow({
              title: this.applyError,
              value: Strings.t(K.retry),
              onTap: () => {
                this.mesh().applySettings();
              }
            })
          }
          if (this.actionError !== '') {
            Column() {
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
            .width('100%')
            .padding({ bottom: 8 })
          }

          Card() {
            Column() {
              this.enableRow()
              Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
              this.statusRow()
            }
            .width('100%')
          }
          if (!this.tunEnabled) {
            Text(Strings.t(K.meshTunOffNote))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ left: 16, right: 16, top: 6 })
          }

          this.dialerSection()

          SectionHeader({ title: Strings.t(K.tailnetThisDevice) })
          Card() {
            Column() {
              FormRow({
                label: Strings.t(K.deviceName),
                text: this.hostname,
                placeholder: Strings.t(K.optional),
                hint: this.hostnameHint(),
                onTextChange: (value: string) => {
                  this.identityDirty = true;
                  this.hostname = value;
                }
              })
              this.saveIdentityButton()
              Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
              SwitchRow({
                title: Strings.t(K.ephemeralDevice),
                isOn: this.ephemeral,
                onToggle: (value: boolean) => {
                  this.applyEdit((s: TailscaleSettings) => {
                    s.ephemeral = value;
                  });
                }
              })
            }
            .width('100%')
          }

          SectionHeader({ title: Strings.t(K.tailnetRouting) })
          Card() {
            Column() {
              SwitchRow({
                title: Strings.t(K.acceptSubnetRoutes),
                isOn: this.acceptRoutes,
                onToggle: (value: boolean) => {
                  this.applyEdit((s: TailscaleSettings) => {
                    s.acceptRoutes = value;
                  });
                }
              })
              Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
              SwitchRow({
                title: Strings.t(K.exitNodeLanAccess),
                isOn: this.exitNodeAllowLanAccess,
                onToggle: (value: boolean) => {
                  this.applyEdit((s: TailscaleSettings) => {
                    s.exitNodeAllowLanAccess = value;
                  });
                }
              })
            }
            .width('100%')
          }

          SectionHeader({
            title: Strings.t(K.tailnetInboundPorts),
            caption: Strings.t(K.tailnetInboundPortsNote)
          })
          Card() {
            Column() {
              FormRow({
                label: 'TCP',
                text: this.tcpText,
                placeholder: Strings.t(K.none),
                hint: this.tcpError,
                onTextChange: (value: string) => {
                  this.onTcpChange(value);
                }
              })
              Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
              FormRow({
                label: 'UDP',
                text: this.udpText,
                placeholder: Strings.t(K.none),
                hint: this.udpError,
                onTextChange: (value: string) => {
                  this.onUdpChange(value);
                }
              })
              if (this.inboundChanged() || this.tcpError !== '' || this.udpError !== '') {
                Row({ space: 10 }) {
                  Text(this.inboundBusy ? '…' : '')
                    .fontSize(this.theme.scaled(13))
                    .fontColor(this.theme.colors.onSurfaceVariant)
                  ActionButton({
                    label: Strings.t(K.save),
                    variant: 'tonal',
                    isEnabled: this.inboundValid() && !this.inboundBusy,
                    onTap: () => {
                      this.saveInbound();
                    }
                  })
                }
                .width('100%')
                .justifyContent(FlexAlign.End)
                .padding({ top: 4, bottom: 4 })
              }
            }
            .width('100%')
          }

          SectionHeader({ title: Strings.t(K.signIn) })
          Card() {
            Column() {
              FormRow({
                label: Strings.t(K.controlServer),
                text: this.controlUrl,
                placeholder: Strings.t(K.tailnetOfficial),
                hint: this.controlUrlHint(),
                onTextChange: (value: string) => {
                  this.identityDirty = true;
                  this.controlUrl = value;
                }
              })
              Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5)
              FormRow({
                label: Strings.t(K.authKey),
                text: this.authKey,
                placeholder: Strings.t(K.tailnetBrowser),
                hint: Strings.t(K.optional),
                masked: true,
                onTextChange: (value: string) => {
                  this.identityDirty = true;
                  this.authKey = value;
                }
              })
              this.saveIdentityButton()
            }
            .width('100%')
          }

          Blank().height(24)
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 24 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .backgroundColor(this.theme.colors.background)
  }
}
