/**
 * General page — port of FlClash v0.9.7 `views/config/general.dart`.
 *
 * Each row is mapped to the concord pin (`schema/api.json` ConfigPatchParams)
 * or to a local pref when the core has no field (settings are honest about
 * that — local rows carry `local` in their hint):
 *
 *   startup:  autoRun (local), onDemand (route)
 *   requests: userAgent → route 'user_agents' (Recipe /global-ua), checkCertificate (local)
 *   inbound:  port → route 'port' (config.patch mixedPort), allowLan (config.patch),
 *             externalController/secret/externalControllerCors (config.patch, host-only:
 *             config.general does not report them → shadow pref), authentication
 *             (config.patch authentication: ['user:pass'])
 *   connection: delayTestTimeout (local), trafficUsage (local), alwaysFindProcess
 *             (config.patch findProcessMode), autoCloseConnections (local),
 *             onlyStatisticsProxy (local)
 *   core:     hosts → route 'hosts' (Recipe /hosts merge), appendSystemDns (local,
 *             Recipe `system://` append), core overrides (general.* → Recipe patch)
 *   logs:     logcat (local)
 *
 * `trafficUsage`, `autoCloseConnections`, `onlyStatisticsProxy`,
 * `checkCertificate`, `openLogs`, `delayTestTimeout` are AppSettingProps in
 * FlClash and have no concord config.patch field → local prefs (SettingsStore
 * `settings.*`), consumed by WS5/WS6 when they build log/connection/usage UIs.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { SettingsState } from '../../services/state/SettingsState';
import { OverrideState, OVERRIDE_DEFAULT_PROFILE } from '../../services/state/OverrideState';
import { OverrideKeySpec, generalOverrideSpecs, DELAY_TEST_TIMEOUT_OPTIONS, corsPatchOf }
  from '../../services/models/ConfigModels';
import { FormField } from '../form/FormTypes';
import { FormFieldsInline } from '../form/FormFieldsInline';
import { overrideFormField, overrideSpecTitle, overrideSpecHint, overrideValueOf, overrideDefaultValue }
  from './OverridePage';
import { Ws2Nav } from './Ws2Nav';
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { SwitchRow } from '../common/SwitchRow';
import { ListRow } from '../common/ListRow';
import { FormRow } from '../common/FormRow';
import { SegmentedControl } from '../common/SegmentedControl';
import { ActionButton } from '../common/ActionButton';
import { BottomSheet } from '../common/Sheet';

function randomToken(len: number): string {
  const chars: string = 'abcdefghijklmnopqrstuvwxyz0123456789';
  let out: string = '';
  for (let i = 0; i < len; i++) {
    out += chars.charAt(Math.floor(Math.random() * chars.length));
  }
  return out;
}

const EXT_CONTROLLER_ADDR: string = '127.0.0.1:9090';

@Component
export struct GeneralPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  @Prop profileId: string = '';
  @State rev: number = 0;
  @State connected: boolean = false;
  @State mixedPort: number = 0;
  @State allowLan: boolean = false;
  @State findProcessAlways: boolean = false;
  @State authUsers: string = '';
  @State statusText: string = '';
  @State overrideSheet: boolean = false;
  @State secretDraft: string = '';
  @State userDraft: string = '';
  @State passDraft: string = '';
  @State extDraft: string = '';
  private state: SettingsState = SettingsState.get();
  private overrides: OverrideState = OverrideState.get();
  private unsub: (() => void) | null = null;
  private draftsSeeded: boolean = false;

  aboutToAppear(): void {
    this.unsub = AppStore.get().subscribe(() => {
      this.sync();
    });
    this.sync();
    this.state.refresh();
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
      this.mixedPort = g.mixedPort;
      this.allowLan = g.allowLan;
      this.findProcessAlways = g.findProcessMode === 'always';
      this.authUsers = g.authentication.length > 0 ? g.authentication[0] : '';
    }
    if (!this.draftsSeeded) {
      this.draftsSeeded = true;
      this.secretDraft = this.state.secret;
      this.passDraft = this.state.authPass;
      this.userDraft = this.authUsers !== '' ? this.authUsers : '';
      this.extDraft = this.state.secret;
    }
    if (this.state.lastError !== '') {
      this.statusText = this.state.lastError;
    } else {
      this.statusText = this.state.lastMessage;
    }
  }

  // ---- patch actions --------------------------------------------------------

  private patchAllowLan(v: boolean): void {
    const p: Record<string, Object> = {};
    p['allowLan'] = v;
    this.state.patch(p, 'allowLan ' + (v ? 'on' : 'off'));
  }

  private patchExtController(v: boolean): void {
    this.state.setExtController(v);
    const p: Record<string, Object> = {};
    p['externalController'] = v ? EXT_CONTROLLER_ADDR : '';
    this.state.patch(p, 'externalController ' + (v ? EXT_CONTROLLER_ADDR : 'off'));
  }

  private applySecret(): void {
    const value: string = this.secretDraft.trim();
    this.state.setSecret(value);
    const p: Record<string, Object> = {};
    p['secret'] = value;
    this.state.patch(p, 'secret updated');
  }

  private patchCors(v: boolean): void {
    this.state.setCors(v);
    const p: Record<string, Object> = {};
    p['externalControllerCors'] = corsPatchOf(v ? ['*'] : [], v ? 1 : -1);
    this.state.patch(p, 'cors ' + (v ? 'on' : 'off'));
  }

  private authLine(): string {
    const user: string = this.userDraft.trim() !== '' ? this.userDraft.trim() : this.authUsers;
    return user + ':' + this.state.authPass;
  }

  private patchAuthentication(v: boolean): void {
    const p: Record<string, Object> = {};
    if (!v) {
      p['authentication'] = [];
      this.state.patch(p, 'authentication off');
      return;
    }
    let user: string = this.authUsers !== '' ? this.authUsers : this.userDraft.trim();
    let pass: string = this.state.authPass;
    if (user === '') {
      user = randomToken(8);
      this.userDraft = user;
    }
    if (pass === '') {
      pass = randomToken(12);
      this.state.setAuthPass(pass);
      this.passDraft = pass;
    }
    p['authentication'] = [user + ':' + pass];
    this.state.patch(p, 'authentication on');
  }

  private applyAccount(): void {
    const user: string = this.userDraft.trim().replace(/:/g, '');
    this.userDraft = user;
    if (user === '') {
      return;
    }
    let pass: string = this.state.authPass;
    if (pass === '') {
      pass = randomToken(12);
      this.state.setAuthPass(pass);
      this.passDraft = pass;
    }
    const p: Record<string, Object> = {};
    p['authentication'] = [user + ':' + pass];
    this.state.patch(p, 'account updated');
  }

  private applyPassword(): void {
    const pass: string = this.passDraft.trim();
    if (pass === '') {
      return;
    }
    this.state.setAuthPass(pass);
    const user: string = this.userDraft.trim() !== '' ? this.userDraft.trim() : this.authUsers;
    const p: Record<string, Object> = {};
    p['authentication'] = [user + ':' + pass];
    this.state.patch(p, 'password updated');
  }

  private patchFindProcess(v: boolean): void {
    const p: Record<string, Object> = {};
    p['findProcessMode'] = v ? 'always' : 'strict';
    this.state.patch(p, 'findProcessMode ' + (v ? 'always' : 'strict'));
  }

  // ---- general override keys (FlClash `_generalOverrideSpec`) --------------

  private overrideFields(): FormField[] {
    const specs: OverrideKeySpec[] = generalOverrideSpecs();
    const out: FormField[] = [];
    const pid: string = this.pid();
    for (let i = 0; i < specs.length; i++) {
      const v: Object | null = this.overrides.get(pid, specs[i].key);
      if (v !== null) {
        out.push(overrideFormField(specs[i], v));
      }
    }
    return out;
  }

  private overridePicked(key: string): boolean {
    return this.overrides.has(this.pid(), key);
  }

  /**
   * The core exposes unifiedDelay / tcpConcurrent / ipv6 through config.patch
   * as well: mirror those general override keys straight to the core so the
   * change takes effect before the next Recipe apply.
   */
  private mirrorOverrideToCore(key: string, value: Object): void {
    const p: Record<string, Object> = {};
    if (key === 'general.unified-delay') {
      p['unifiedDelay'] = value === true;
    } else if (key === 'general.tcp-concurrent') {
      p['tcpConcurrent'] = value === true;
    } else if (key === 'general.ipv6') {
      p['ipv6'] = value === true;
    } else {
      return;
    }
    this.state.patch(p, key);
  }

  private onOverrideChange(next: FormField): void {
    const v: Object = overrideValueOf(next);
    this.overrides.set(this.pid(), next.id, v);
    this.mirrorOverrideToCore(next.id, v);
    this.rev = this.rev + 1;
  }

  private toggleOverride(spec: OverrideKeySpec): void {
    if (this.overrides.has(this.pid(), spec.key)) {
      this.overrides.remove(this.pid(), spec.key);
    } else {
      const v: Object = overrideDefaultValue('general', spec);
      this.overrides.set(this.pid(), spec.key, v);
      this.mirrorOverrideToCore(spec.key, v);
    }
    this.rev = this.rev + 1;
  }

  private delayIndex(): number {
    const cur: number = this.state.delayTestTimeout;
    for (let i = 0; i < DELAY_TEST_TIMEOUT_OPTIONS.length; i++) {
      if (DELAY_TEST_TIMEOUT_OPTIONS[i] === cur) {
        return i;
      }
    }
    return DELAY_TEST_TIMEOUT_OPTIONS.length - 1;
  }

  // ---- builders -------------------------------------------------------------

  @Builder
  statusLine() {
    if (this.statusText !== '') {
      Text(this.statusText)
        .fontSize(this.theme.scaled(12))
        .fontColor(this.state.lastError !== '' ? this.theme.colors.error : this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 4, right: 4, top: 2, bottom: 0 })
    } else if (!this.connected) {
      // Friendly state while the core has no applied config / is not connected
      // (instead of the raw RPC error `conflict: config.apply has not run`).
      Text(Strings.t(K.coreDisconnected))
        .fontSize(this.theme.scaled(12))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 4, right: 4, top: 2, bottom: 0 })
    }
  }

  @Builder
  startupSection() {
    SectionHeader({ title: Strings.t(K.startupAndBackground) })
    Card({ inset: 12 }) {
      Column() {
        SwitchRow({
          title: Strings.t(K.autoRun),
          subtitle: Strings.t(K.autoRunDesc) + ' · local',
          isOn: this.state.autoRun,
          onToggle: (v: boolean) => {
            this.state.setAutoRun(v);
          }
        })
        ListRow({
          title: Strings.t(K.onDemand),
          onTap: () => {
            Ws2Nav.open('ondemand');
          }
        })
      }
      .width('100%')
    }
  }

  @Builder
  requestsSection() {
    SectionHeader({ title: Strings.t(K.requests) })
    Card({ inset: 12 }) {
      Column() {
        ListRow({
          title: Strings.t(K.userAgent),
          value: this.overrides.effectiveGlobalUa(),
          onTap: () => {
            Ws2Nav.open('user_agents');
          }
        })
        SwitchRow({
          title: Strings.t(K.checkCertificate),
          subtitle: Strings.t(K.checkCertificateDesc) + ' · local',
          isOn: this.state.checkCertificate,
          onToggle: (v: boolean) => {
            this.state.setCheckCertificate(v);
          }
        })
      }
      .width('100%')
    }
  }

  @Builder
  inboundSection() {
    SectionHeader({
      title: Strings.t(K.inbound),
      caption: Strings.t(K.externalControllerDesc) + '\n' + Strings.t(K.externalControllerCorsDesc)
    })
    Card({ inset: 12 }) {
      Column() {
        ListRow({
          title: Strings.t(K.port),
          value: this.connected ? this.mixedPort.toString() : '--',
          onTap: () => {
            Ws2Nav.open('port');
          }
        })
        SwitchRow({
          title: Strings.t(K.allowLan),
          isOn: this.allowLan,
          interactive: this.connected,
          onToggle: (v: boolean) => {
            this.patchAllowLan(v);
          }
        })
        SwitchRow({
          title: Strings.t(K.externalController),
          isOn: this.state.extController,
          interactive: this.connected,
          onToggle: (v: boolean) => {
            this.patchExtController(v);
          }
        })
        if (this.state.extController) {
          FormRow({
            label: Strings.t(K.externalControllerSecret),
            text: this.secretDraft,
            placeholder: 'secret',
            hint: 'config.patch secret (host-only; config.general does not report it)',
            onTextChange: (v: string) => {
              this.secretDraft = v;
            }
          })
          Row() {
            ActionButton({
              label: Strings.t(K.save),
              variant: 'tonal',
              isEnabled: this.connected,
              onTap: () => {
                this.applySecret();
              }
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.End)
          .padding({ bottom: 4 })

          SwitchRow({
            title: Strings.t(K.externalControllerCors),
            subtitle: Strings.t(K.externalControllerCorsDesc),
            isOn: this.state.cors,
            interactive: this.connected,
            onToggle: (v: boolean) => {
              this.patchCors(v);
            }
          })
        }
        SwitchRow({
          title: Strings.t(K.authentication),
          subtitle: this.authUsers !== '' ? (Strings.t(K.account) + ': ' + this.authUsers) : '',
          isOn: this.authUsers !== '',
          interactive: this.connected,
          onToggle: (v: boolean) => {
            this.patchAuthentication(v);
          }
        })
        if (this.authUsers !== '') {
          FormRow({
            label: Strings.t(K.account),
            text: this.userDraft,
            hint: 'config.patch authentication (user:password)',
            onTextChange: (v: string) => {
              this.userDraft = v;
            }
          })
          FormRow({
            label: Strings.t(K.password),
            text: this.passDraft,
            masked: false,
            hint: 'password is write-only: config.general reports user names only',
            onTextChange: (v: string) => {
              this.passDraft = v;
            }
          })
          Row({ space: 8 }) {
            ActionButton({
              label: Strings.t(K.save) + ' ' + Strings.t(K.account),
              variant: 'tonal',
              isEnabled: this.connected,
              onTap: () => {
                this.applyAccount();
              }
            })
            ActionButton({
              label: Strings.t(K.save) + ' ' + Strings.t(K.password),
              variant: 'tonal',
              isEnabled: this.connected,
              onTap: () => {
                this.applyPassword();
              }
            })
          }
          .width('100%')
          .justifyContent(FlexAlign.End)
          .padding({ bottom: 4 })
        }
      }
      .width('100%')
    }
  }

  @Builder
  connectionSection() {
    SectionHeader({ title: Strings.t(K.connection) })
    Card({ inset: 12 }) {
      Column() {
        Column({ space: 4 }) {
          Text(Strings.t(K.delayTestTimeout))
            .fontSize(this.theme.scaled(15))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
          SegmentedControl({
            options: ['500', '1000', '2000', '5000', '8000'],
            values: ['500', '1000', '2000', '5000', '8000'],
            selected: DELAY_TEST_TIMEOUT_OPTIONS[this.delayIndex()].toString(),
            onSelect: (v: string) => {
              this.state.setDelayTestTimeout(Number(v));
              this.rev = this.rev + 1;
            }
          })
          Text('local · ' + Strings.t(K.delayTestTimeout))
            .fontSize(this.theme.scaled(12))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
        }
        .width('100%')
        .padding({ left: 4, right: 4, top: 8, bottom: 8 })

        SwitchRow({
          title: Strings.t(K.trafficUsage),
          subtitle: 'local',
          isOn: this.state.trafficStatistics,
          onToggle: (v: boolean) => {
            this.state.setTrafficStatistics(v);
            this.rev = this.rev + 1;
          }
        })
        SwitchRow({
          title: Strings.t(K.alwaysFindProcess),
          subtitle: this.state.trafficStatistics ? 'follows ' + Strings.t(K.trafficUsage) : 'config.patch findProcessMode',
          isOn: this.state.trafficStatistics ? true : this.findProcessAlways,
          interactive: this.connected && !this.state.trafficStatistics,
          onToggle: (v: boolean) => {
            this.patchFindProcess(v);
          }
        })
        SwitchRow({
          title: Strings.t(K.autoCloseConnections),
          subtitle: 'local',
          isOn: this.state.closeConnections,
          onToggle: (v: boolean) => {
            this.state.setCloseConnections(v);
            this.rev = this.rev + 1;
          }
        })
        SwitchRow({
          title: Strings.t(K.onlyStatisticsProxy),
          subtitle: 'local',
          isOn: this.state.onlyStatisticsProxy,
          onToggle: (v: boolean) => {
            this.state.setOnlyStatisticsProxy(v);
            this.rev = this.rev + 1;
          }
        })
      }
      .width('100%')
    }
  }

  @Builder
  coreSection() {
    SectionHeader({
      title: Strings.t(K.core),
      caption: Strings.t(K.generalOverrideDesc),
      action: Strings.t(K.overrideEntries),
      onAction: () => {
        this.overrideSheet = true;
      }
    })
    Card({ inset: 12 }) {
      Column() {
        ListRow({
          title: 'Hosts',
          value: Object.keys(this.overrides.hosts(this.pid())).length === 0 ? Strings.t(K.none) :
            Strings.t(K.itemsCount, [Object.keys(this.overrides.hosts(this.pid())).length]),
          onTap: () => {
            Ws2Nav.open('hosts', this.profileId);
          }
        })
        SwitchRow({
          title: Strings.t(K.appendSystemDns),
          subtitle: 'local · Recipe: append system:// to dns.nameserver',
          isOn: this.state.appendSystemDns,
          onToggle: (v: boolean) => {
            this.state.setAppendSystemDns(v);
            this.rev = this.rev + 1;
          }
        })
        if (this.overrideFields().length > 0) {
          FormFieldsInline({
            fields: this.overrideFields(),
            onFieldChange: (next: FormField) => {
              this.onOverrideChange(next);
            }
          })
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @Builder
  logsSection() {
    SectionHeader({ title: Strings.t(K.logsAndDiagnostics), caption: Strings.t(K.logcatDesc) })
    Card({ inset: 12 }) {
      Column() {
        SwitchRow({
          title: Strings.t(K.logcat),
          subtitle: 'local',
          isOn: this.state.openLogs,
          onToggle: (v: boolean) => {
            this.state.setOpenLogs(v);
            this.rev = this.rev + 1;
          }
        })
      }
      .width('100%')
    }
  }

  @Builder
  overrideSheetBody() {
    Column() {
      ForEach(generalOverrideSpecs(), (spec: OverrideKeySpec) => {
        ListRow({
          title: overrideSpecTitle(spec),
          subtitle: overrideSpecHint(spec),
          value: this.overridePicked(spec.key) ? '✓' : '',
          showChevron: false,
          onTap: () => {
            this.toggleOverride(spec);
          }
        })
      }, (spec: OverrideKeySpec) => spec.key + ':' + (this.overridePicked(spec.key) ? '1' : '0'))
    }
    .width('100%')
  }

  build() {
    Stack() {
      Scroll() {
        Column({ space: 4 }) {
          this.statusLine()
          this.startupSection()
          this.requestsSection()
          this.inboundSection()
          this.connectionSection()
          this.coreSection()
          this.logsSection()
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 6, bottom: 28 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      BottomSheet({ visible: $overrideSheet, title: Strings.t(K.overrideEntries), maxHeightRatio: 0.7 }) {
        this.overrideSheetBody()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
