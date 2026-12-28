/**
 * TUN page (S3) — port of the parts of FlClash `views/config/tun.dart` that
 * apply on HarmonyOS, split honestly into three blocks:
 *
 *  1. Core TUN — `config.patch {tun}`. The concord pin TunPatch accepts only
 *     `enable` (required), `device` and `autoRoute`; `autoDetectInterface`,
 *     `dnsHijack`, `mtu` of the applied config are shown read-only from
 *     `config.general` (they come from the profile / Recipe patch, not from
 *     config.patch).
 *  2. Local TUN creation params — what VpnExtension hands to `conn.create`
 *     (VpnConfig) and `tun.start` (address CIDR, mtu, dns). Stored in
 *     AppStore.settings (settings.json); NOT sent to the core by config.patch.
 *  3. Profile TUN overrides — FlClash TunOverrideKey editor (mtu,
 *     congestion-controller, strict-route, route-address,
 *     route-exclude-address, dns-hijack, udp-timeout, include/exclude
 *     interface/uid/ports) → Recipe patch via OverrideState ('tun' section).
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { SettingsState } from '../../services/state/SettingsState';
import { OverrideState, OVERRIDE_DEFAULT_PROFILE } from '../../services/state/OverrideState';
import { tunPatchOf } from '../../services/models/ConfigModels';
import { Ws2Nav } from './Ws2Nav';
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { SwitchRow } from '../common/SwitchRow';
import { ListRow } from '../common/ListRow';
import { FormRow } from '../common/FormRow';
import { ActionButton } from '../common/ActionButton';

@Component
export struct TunPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop profileId: string = '';
  @State rev: number = 0;
  @State connected: boolean = false;
  @State tunEnable: boolean = false;
  @State tunAutoRoute: boolean = false;
  @State tunDevice: string = '';
  @State tunAutoDetect: boolean = false;
  @State tunMtu: number = 0;
  @State tunDnsHijack: string[] = [];
  @State deviceDraft: string = '';
  @State mtuDraft: string = '';
  @State addressDraft: string = '';
  @State dnsDraft: string = '';
  @State statusText: string = '';
  private state: SettingsState = SettingsState.get();
  private unsub: (() => void) | null = null;
  private draftsSeeded: boolean = false;

  aboutToAppear(): void {
    this.unsub = AppStore.get().subscribe(() => {
      this.sync();
    });
    this.sync();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private pid(): string {
    return this.profileId !== '' ? this.profileId : OVERRIDE_DEFAULT_PROFILE;
  }

  private sync(): void {
    this.rev = this.rev + 1;
    const g = this.state.general;
    this.connected = g !== null;
    if (g !== null) {
      this.tunEnable = g.tun.enable;
      this.tunAutoRoute = g.tun.autoRoute;
      this.tunDevice = g.tun.device;
      this.tunAutoDetect = g.tun.autoDetectInterface;
      this.tunMtu = g.tun.mtu;
      this.tunDnsHijack = g.tun.dnsHijack.slice();
    }
    if (!this.draftsSeeded) {
      this.draftsSeeded = true;
      this.deviceDraft = g !== null ? g.tun.device : '';
      const local = this.state.localSettings();
      this.mtuDraft = local.mtu.toString();
      this.addressDraft = local.ipv4Address;
      this.dnsDraft = local.dnsServer;
    }
    this.statusText = this.state.lastError !== '' ? this.state.lastError : this.state.lastMessage;
  }

  // ---- config.patch {tun} ---------------------------------------------------

  private patchEnable(v: boolean): void {
    const p: Record<string, Object> = {};
    p['tun'] = tunPatchOf(v, '', -1);
    this.state.patch(p, 'tun.enable ' + (v ? 'on' : 'off'));
  }

  private patchAutoRoute(v: boolean): void {
    const p: Record<string, Object> = {};
    p['tun'] = tunPatchOf(this.tunEnable, '', v ? 1 : 0);
    this.state.patch(p, 'tun.autoRoute ' + (v ? 'on' : 'off'));
  }

  private applyDevice(): void {
    const p: Record<string, Object> = {};
    p['tun'] = tunPatchOf(this.tunEnable, this.deviceDraft.trim(), -1);
    this.state.patch(p, 'tun.device ' + this.deviceDraft.trim());
  }

  // ---- local TUN creation params ---------------------------------------------

  private applyMtu(): void {
    const n: number = Number(this.mtuDraft);
    if (!isFinite(n)) {
      return;
    }
    this.state.setLocalMtu(n);
    this.mtuDraft = this.state.localSettings().mtu.toString();
  }

  private applyAddress(): void {
    this.state.setLocalAddress(this.addressDraft);
    this.addressDraft = this.state.localSettings().ipv4Address;
  }

  private applyDns(): void {
    this.state.setLocalDns(this.dnsDraft);
    this.dnsDraft = this.state.localSettings().dnsServer;
  }

  @Builder
  coreTunSection() {
    SectionHeader({ title: 'TUN · config.patch' })
    Card({ inset: 12 }) {
      Column() {
        SwitchRow({
          title: 'TUN',
          subtitle: 'config.patch {tun:{enable}}',
          isOn: this.tunEnable,
          interactive: this.connected,
          onToggle: (v: boolean) => {
            this.patchEnable(v);
          }
        })
        SwitchRow({
          title: 'Auto Route',
          subtitle: 'config.patch {tun:{enable, autoRoute}}',
          isOn: this.tunAutoRoute,
          interactive: this.connected,
          onToggle: (v: boolean) => {
            this.patchAutoRoute(v);
          }
        })
        FormRow({
          label: 'Device',
          text: this.deviceDraft,
          placeholder: 'utun / tun0',
          hint: 'config.patch {tun:{enable, device}}',
          onTextChange: (v: string) => {
            this.deviceDraft = v;
          }
        })
        Row() {
          ActionButton({
            label: Strings.t(K.save),
            variant: 'tonal',
            isEnabled: this.connected,
            onTap: () => {
              this.applyDevice();
            }
          })
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
        .padding({ bottom: 6 })
      }
      .width('100%')
    }
  }

  @Builder
  appliedSection() {
    SectionHeader({ title: 'Applied TUN (config.general)', caption: 'read-only · comes from the profile / Recipe patch' })
    Card({ inset: 12 }) {
      Column() {
        this.infoRow('autoDetectInterface', this.connected ? (this.tunAutoDetect ? 'true' : 'false') : '--')
        this.infoRow('mtu', this.connected ? this.tunMtu.toString() : '--')
        this.infoRow('dnsHijack', this.connected ? (this.tunDnsHijack.length > 0 ? this.tunDnsHijack.join(', ') : '--') : '--')
        this.infoRow('device', this.connected && this.tunDevice !== '' ? this.tunDevice : '--')
      }
      .width('100%')
    }
  }

  @Builder
  infoRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(this.theme.scaled(14))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
      Text(value)
        .fontSize(this.theme.scaled(13))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .constraintSize({ maxWidth: '55%' })
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  localSection() {
    SectionHeader({ title: 'Local TUN', caption: 'local · VpnExtension conn.create + tun.start (not config.patch)' })
    Card({ inset: 12 }) {
      Column() {
        FormRow({
          label: 'MTU',
          text: this.mtuDraft,
          hint: 'local · tun.start mtu (1280–65535)',
          numeric: true,
          onTextChange: (v: string) => {
            this.mtuDraft = v;
          }
        })
        FormRow({
          label: 'Address',
          text: this.addressDraft,
          placeholder: '172.19.0.1',
          hint: 'local · tun.start address (CIDR /30) + VpnConfig address',
          onTextChange: (v: string) => {
            this.addressDraft = v;
          }
        })
        FormRow({
          label: 'DNS',
          text: this.dnsDraft,
          placeholder: '223.5.5.5',
          hint: 'local · tun.start dns (VpnConfig dns also adds 172.19.0.2)',
          onTextChange: (v: string) => {
            this.dnsDraft = v;
          }
        })
        SwitchRow({
          title: 'IPv6',
          subtitle: 'local · adds fdfe:dcba:9876::1/126 + dns ::2 to VpnConfig',
          isOn: this.state.localSettings().ipv6Enabled,
          onToggle: (v: boolean) => {
            this.state.setLocalIpv6(v);
            this.rev = this.rev + 1;
          }
        })
        Row({ space: 8 }) {
          ActionButton({
            label: Strings.t(K.save) + ' MTU',
            variant: 'tonal',
            onTap: () => {
              this.applyMtu();
            }
          })
          ActionButton({
            label: Strings.t(K.save) + ' Address',
            variant: 'tonal',
            onTap: () => {
              this.applyAddress();
            }
          })
          ActionButton({
            label: Strings.t(K.save) + ' DNS',
            variant: 'tonal',
            onTap: () => {
              this.applyDns();
            }
          })
        }
        .width('100%')
        .justifyContent(FlexAlign.End)
        .padding({ top: 4, bottom: 6 })
      }
      .width('100%')
    }
  }

  @Builder
  overrideSection() {
    SectionHeader({ title: 'TUN overrides', caption: Strings.t(K.tunOverrideDesc) })
    Card({ inset: 12 }) {
      Column() {
        ListRow({
          title: Strings.t(K.overrideEntries),
          value: OverrideState.get().keysOf(this.pid()).length > 0 ? '✓' : '',
          onTap: () => {
            Ws2Nav.open('tun_override', this.profileId);
          }
        })
      }
      .width('100%')
    }
  }

  build() {
    Scroll() {
      Column({ space: 4 }) {
        if (this.statusText !== '') {
          Text(this.statusText)
            .fontSize(this.theme.scaled(12))
            .fontColor(this.state.lastError !== '' ? this.theme.colors.error : this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 4, right: 4, top: 2 })
        }
        this.coreTunSection()
        this.appliedSection()
        this.localSection()
        this.overrideSection()
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 6, bottom: 28 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .backgroundColor(this.theme.colors.background)
  }
}
