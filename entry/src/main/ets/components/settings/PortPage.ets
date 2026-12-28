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
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { ListRow } from '../common/ListRow';
import { FormRow } from '../common/FormRow';
import { ActionButton } from '../common/ActionButton';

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
    });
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
      this.statusText = Strings.t(K.portTip);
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
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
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

        SectionHeader({ title: Strings.t(K.mixedPort), caption: 'config.patch {mixedPort} (u16, 1–65535)' })
        Card({ inset: 12 }) {
          Column() {
            FormRow({
              label: Strings.t(K.mixedPort),
              text: this.mixedDraft,
              placeholder: '7890',
              hint: Strings.t(K.portTip),
              numeric: true,
              onTextChange: (v: string) => {
                this.mixedDraft = v;
              }
            })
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
            .padding({ top: 4, bottom: 6 })
          }
          .width('100%')
        }

        SectionHeader({ title: Strings.t(K.portValue), caption: 'config.general · read-only (not in ConfigPatchParams)' })
        Card({ inset: 12 }) {
          Column() {
            this.infoRow('mixedPort', this.connected ? this.mixedPort.toString() : '--')
            this.infoRow('port (HTTP)', this.connected ? this.port.toString() : '--')
            this.infoRow('socksPort', this.connected ? this.socksPort.toString() : '--')
            this.infoRow('redirPort', this.connected ? this.redirPort.toString() : '--')
            this.infoRow('tproxyPort', this.connected ? this.tproxyPort.toString() : '--')
            if (!this.connected) {
              ListRow({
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
