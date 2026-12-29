/**
 * Port page — FlClash `views/config/general/port_form.dart` on the concord
 * pin: ConfigPatchParams only carries `mixedPort` (u16). The other listener
 * ports (`port`, `socksPort`, `redirPort`, `tproxyPort`) exist in
 * GeneralState but are not patchable, so they are shown read-only.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { SettingsState } from '../../services/state/SettingsState';
import { DEFAULT_MIXED_PORT } from '../../services/models/ConfigModels';
import { ActionButton } from '../common/ActionButton';
import { SettingsSection, SettingsDivider, SettingsInputRow, SettingsInfoRow, SettingsLinkRow }
  from './SettingsKit';

@Component
export struct PortPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @State rev: number = 0;
  @State connected: boolean = false;
  @State mixedPort: number = 0;
  @State port: number = 0;
  @State socksPort: number = 0;
  @State redirPort: number = 0;
  @State tproxyPort: number = 0;
  @State mixedDraft: string = '';
  @State statusText: string = '';
  private state: SettingsState = SettingsState.get();
  private unsub: (() => void) | null = null;
  private seeded: boolean = false;

  aboutToAppear(): void {
    this.unsub = AppStore.get().subscribe(() => {
      this.sync();
    }, ['settings', 'core']);
    this.sync();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private sync(): void {
    this.rev = this.rev + 1;
    const g = this.state.general;
    this.connected = g !== null;
    if (g !== null) {
      this.mixedPort = g.mixedPort;
      this.port = g.port;
      this.socksPort = g.socksPort;
      this.redirPort = g.redirPort;
      this.tproxyPort = g.tproxyPort;
      if (!this.seeded) {
        this.seeded = true;
        this.mixedDraft = g.mixedPort.toString();
      }
    }
    this.statusText = this.state.lastError !== '' ? this.state.lastError : this.state.lastMessage;
  }

  private async applyMixed(): Promise<void> {
    const n: number = Number(this.mixedDraft);
    if (!isFinite(n) || n <= 0 || n > 65535 || Math.floor(n) !== n) {
      this.statusText = Strings.t(K.portTip, [Strings.t(K.mixedPort)]);
      return;
    }
    const p: Record<string, Object> = {};
    p['mixedPort'] = n;
    await this.state.patch(p, 'mixedPort ' + n);
  }

  private async resetMixed(): Promise<void> {
    const p: Record<string, Object> = {};
    p['mixedPort'] = DEFAULT_MIXED_PORT;
    this.mixedDraft = DEFAULT_MIXED_PORT.toString();
    await this.state.patch(p, 'mixedPort ' + DEFAULT_MIXED_PORT);
  }

  build() {
    Scroll() {
      Column() {
        if (this.statusText !== '') {
          Text(this.statusText)
            .fontSize(this.theme.scaled(13))
            .fontColor(this.state.lastError !== '' ? this.theme.colors.error : this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(17))
            .width('100%')
            .padding({ left: 16, right: 16, top: 2 })
        }

        SettingsSection({
          title: Strings.t(K.mixedPort),
          footer: 'config.patch {mixedPort} (u16, 1–65535)'
        }) {
          Column() {
            SettingsInputRow({
              label: Strings.t(K.mixedPort),
              text: this.mixedDraft,
              placeholder: '7890',
              hint: Strings.t(K.portTip, [Strings.t(K.mixedPort)]),
              numeric: true,
              onTextChange: (v: string) => {
                this.mixedDraft = v;
              }
            })
            SettingsDivider()
            Row({ space: 8 }) {
              ActionButton({
                label: Strings.t(K.reset),
                variant: 'outlined',
                isEnabled: this.connected,
                onTap: () => {
                  this.resetMixed();
                }
              })
              ActionButton({
                label: Strings.t(K.save),
                variant: 'filled',
                isEnabled: this.connected,
                onTap: () => {
                  this.applyMixed();
                }
              })
            }
            .width('100%')
            .justifyContent(FlexAlign.End)
            .padding({ left: 16, right: 16, top: 4, bottom: 12 })
          }
          .width('100%')
        }

        SettingsSection({
          title: Strings.t(K.port),
          footer: 'config.general · read-only (not in ConfigPatchParams)'
        }) {
          Column() {
            SettingsInfoRow({ title: 'mixedPort', value: this.connected ? this.mixedPort.toString() : '--' })
            SettingsDivider()
            SettingsInfoRow({ title: 'port (HTTP)', value: this.connected ? this.port.toString() : '--' })
            SettingsDivider()
            SettingsInfoRow({ title: 'socksPort', value: this.connected ? this.socksPort.toString() : '--' })
            SettingsDivider()
            SettingsInfoRow({ title: 'redirPort', value: this.connected ? this.redirPort.toString() : '--' })
            SettingsDivider()
            SettingsInfoRow({ title: 'tproxyPort', value: this.connected ? this.tproxyPort.toString() : '--' })
            if (!this.connected) {
              SettingsDivider()
              SettingsLinkRow({
                title: 'config.general unavailable — core not connected',
                showChevron: false,
                disabled: true
              })
            }
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 2, bottom: 28 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .backgroundColor(this.theme.colors.background)
  }
}
