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
import { ThemeManager, ThemeRadius, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { locationKeepAlive } from '../../services/LocationKeepAlive';
import { SettingsState } from '../../services/state/SettingsState';
import { OverrideState, OVERRIDE_DEFAULT_PROFILE } from '../../services/state/OverrideState';
import { OverrideKeySpec, generalOverrideSpecs, DELAY_TEST_TIMEOUT_OPTIONS, corsPatchOf }
  from '../../services/models/ConfigModels';
import { FormField, FIELD_SWITCH } from '../form/FormTypes';
import { overrideFormField, overrideSpecTitle, overrideSpecHint, overrideValueOf, overrideDefaultValue }
  from './OverridePage';
import { Ws2Nav } from './Ws2Nav';
import { BottomSheet } from '../common/Sheet';
import { AppDialog } from '../common/Dialog';
import { Glyph } from '../common/Glyph';
import { SettingsSection, SettingsDivider, SettingsToggleRow, SettingsLinkRow, SettingsOptionRow,
  SettingsActionRow, SettingsCheckRow, withAlpha } from './SettingsKit';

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
  @StorageProp('locationKeepAlive') keepAlive: boolean = false;
  @StorageProp('locationKeepAlivePending') keepPending: boolean = false;
  @StorageProp('locationKeepAliveStatus') keepStatus: string = '';
  @State rev: number = 0;
  @State connected: boolean = false;
  @State mixedPort: number = 0;
  @State allowLan: boolean = false;
  @State findProcessAlways: boolean = false;
  @State authUsers: string = '';
  @State statusText: string = '';
  @State overrideSheet: boolean = false;
  @State delaySheet: boolean = false;
  @State inputDialog: boolean = false;
  @State inputTarget: string = '';
  @State inputValue: string = '';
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

  // ---- inline input dialog --------------------------------------------------

  private openInput(target: string, initial: string): void {
    this.inputTarget = target;
    this.inputValue = initial;
    this.inputDialog = true;
  }

  private findGeneralSpec(key: string): OverrideKeySpec | null {
    const specs: OverrideKeySpec[] = generalOverrideSpecs();
    for (let i = 0; i < specs.length; i++) {
      if (specs[i].key === key) {
        return specs[i];
      }
    }
    return null;
  }

  private inputTitle(): string {
    if (this.inputTarget === 'secret') {
      return Strings.t(K.externalControllerSecret);
    }
    if (this.inputTarget === 'user') {
      return Strings.t(K.account);
    }
    if (this.inputTarget === 'pass') {
      return Strings.t(K.password);
    }
    const spec: OverrideKeySpec | null = this.findGeneralSpec('general.test-url');
    return spec !== null ? overrideSpecTitle(spec) : 'Test URL';
  }

  private inputPlaceholder(): string {
    if (this.inputTarget === 'secret') {
      return 'secret';
    }
    if (this.inputTarget === 'user') {
      return Strings.t(K.account);
    }
    if (this.inputTarget === 'pass') {
      return Strings.t(K.password);
    }
    return 'https://www.gstatic.com/generate_204';
  }

  private inputSaveEnabled(): boolean {
    return this.inputTarget === 'testurl' || this.connected;
  }

  /**
   * Alert fields take the gray capsule fill of AppDialog's other button
   * (surfaceContainer): distinct from the floating panel in both modes
   * (surface in light, surfaceContainerHigh in dark).
   */
  private inputFill(): string {
    return this.theme.colors.surfaceContainer;
  }

  private confirmInput(): void {
    if (!this.inputSaveEnabled()) {
      return;
    }
    if (this.inputTarget === 'secret') {
      this.secretDraft = this.inputValue;
      this.applySecret();
    } else if (this.inputTarget === 'user') {
      this.userDraft = this.inputValue;
      this.applyAccount();
    } else if (this.inputTarget === 'pass') {
      this.passDraft = this.inputValue;
      this.applyPassword();
    } else if (this.inputTarget === 'testurl') {
      const spec: OverrideKeySpec | null = this.findGeneralSpec('general.test-url');
      if (spec !== null) {
        const f: FormField = overrideFormField(spec, this.inputValue);
        f.text = this.inputValue.trim();
        this.onOverrideChange(f);
      }
    }
  }

  // ---- general override keys (FlClash `_generalOverrideSpec`) --------------

  private overrideBool(key: string): boolean {
    return this.overrides.get(this.pid(), key) === true;
  }

  private overrideText(key: string): string {
    const v: Object | null = this.overrides.get(this.pid(), key);
    return v !== null && v !== undefined ? String(v) : '';
  }

  private pickedOverrideSpecs(): OverrideKeySpec[] {
    const specs: OverrideKeySpec[] = generalOverrideSpecs();
    const out: OverrideKeySpec[] = [];
    for (let i = 0; i < specs.length; i++) {
      if (this.overrides.has(this.pid(), specs[i].key)) {
        out.push(specs[i]);
      }
    }
    return out;
  }

  private remainingOverrideSpecs(): OverrideKeySpec[] {
    const specs: OverrideKeySpec[] = generalOverrideSpecs();
    const out: OverrideKeySpec[] = [];
    for (let i = 0; i < specs.length; i++) {
      if (!this.overrides.has(this.pid(), specs[i].key)) {
        out.push(specs[i]);
      }
    }
    return out;
  }

  private overrideRowKey(spec: OverrideKeySpec): string {
    if (spec.kind === FIELD_SWITCH) {
      return spec.key + ':' + (this.overrideBool(spec.key) ? '1' : '0');
    }
    return spec.key + ':' + this.overrideText(spec.key);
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

  private flipOverrideSwitch(spec: OverrideKeySpec, current: boolean): void {
    const f: FormField = overrideFormField(spec, current);
    f.boolValue = !current;
    this.onOverrideChange(f);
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
        .fontSize(this.theme.scaled(13))
        .fontColor(this.state.lastError !== '' ? this.theme.colors.error : this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(17))
        .width('100%')
        .padding({ left: 16, right: 16, top: 2 })
    } else if (!this.connected) {
      // Friendly state while the core has no applied config / is not connected
      // (instead of the raw RPC error `conflict: config.apply has not run`).
      Text(Strings.t(K.coreDisconnected))
        .fontSize(this.theme.scaled(13))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .lineHeight(this.theme.scaled(17))
        .width('100%')
        .padding({ left: 16, right: 16, top: 2 })
    }
  }

  @Builder
  startupSection() {
    SettingsSection({
      title: Strings.t(K.startupAndBackground),
      footer: Strings.t(K.autoRunDesc) + ' · local'
    }) {
      Column() {
        SettingsToggleRow({
          title: Strings.t(K.autoRun),
          isOn: this.state.autoRun,
          onToggle: (v: boolean) => {
            this.state.setAutoRun(v);
          }
        })
        SettingsDivider()
        SettingsToggleRow({
          title: Strings.t('keepAliveTitle'),
          subtitle: Strings.t(this.keepStatus || 'keepAliveHint'),
          isOn: this.keepAlive || this.keepPending,
          interactive: !this.keepPending,
          onToggle: (v: boolean) => {
            locationKeepAlive.toggle(v);
          }
        })
        SettingsDivider()
        SettingsLinkRow({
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
    SettingsSection({
      title: Strings.t(K.requests),
      footer: Strings.t(K.checkCertificateDesc) + ' · local'
    }) {
      Column() {
        SettingsLinkRow({
          title: Strings.t(K.userAgent),
          subtitle: this.overrides.effectiveGlobalUa(),
          onTap: () => {
            Ws2Nav.open('user_agents');
          }
        })
        SettingsDivider()
        SettingsToggleRow({
          title: Strings.t(K.checkCertificate),
          isOn: this.state.checkCertificate,
          onToggle: (v: boolean) => {
            this.state.setCheckCertificate(v);
          }
        })
      }
      .width('100%')
    }
  }

  private inboundFooter(): string {
    let out: string = Strings.t(K.externalControllerDesc);
    if (this.state.extController) {
      out += '\n' + Strings.t(K.externalControllerCorsDesc);
      out += '\nconfig.patch secret (host-only; config.general does not report it)';
    }
    if (this.authUsers !== '') {
      out += '\nconfig.patch authentication (user:password)';
      out += '\npassword is write-only: config.general reports user names only';
    }
    return out;
  }

  @Builder
  inboundSection() {
    SettingsSection({
      title: Strings.t(K.inbound),
      footer: this.inboundFooter()
    }) {
      Column() {
        SettingsLinkRow({
          title: Strings.t(K.port),
          subtitle: this.connected ? this.mixedPort.toString() : '--',
          onTap: () => {
            Ws2Nav.open('port');
          }
        })
        SettingsDivider()
        SettingsToggleRow({
          title: Strings.t(K.allowLan),
          isOn: this.allowLan,
          interactive: this.connected,
          onToggle: (v: boolean) => {
            this.patchAllowLan(v);
          }
        })
        SettingsDivider()
        SettingsToggleRow({
          title: Strings.t(K.externalController),
          isOn: this.state.extController,
          interactive: this.connected,
          onToggle: (v: boolean) => {
            this.patchExtController(v);
          }
        })
        if (this.state.extController) {
          SettingsDivider()
          SettingsLinkRow({
            title: Strings.t(K.externalControllerSecret),
            subtitle: this.secretDraft,
            showChevron: false,
            onTap: () => {
              this.openInput('secret', this.secretDraft);
            }
          })
          SettingsDivider()
          SettingsToggleRow({
            title: Strings.t(K.externalControllerCors),
            subtitle: Strings.t(K.externalControllerCorsDesc),
            isOn: this.state.cors,
            interactive: this.connected,
            onToggle: (v: boolean) => {
              this.patchCors(v);
            }
          })
        }
        SettingsDivider()
        SettingsToggleRow({
          title: Strings.t(K.authentication),
          subtitle: this.authUsers !== '' ? (Strings.t(K.account) + ': ' + this.authUsers) : '',
          isOn: this.authUsers !== '',
          interactive: this.connected,
          onToggle: (v: boolean) => {
            this.patchAuthentication(v);
          }
        })
        if (this.authUsers !== '') {
          SettingsDivider()
          SettingsLinkRow({
            title: Strings.t(K.account),
            subtitle: this.userDraft !== '' ? this.userDraft : this.authUsers,
            showChevron: false,
            onTap: () => {
              this.openInput('user', this.userDraft !== '' ? this.userDraft : this.authUsers);
            }
          })
          SettingsDivider()
          SettingsLinkRow({
            title: Strings.t(K.password),
            subtitle: this.passDraft,
            showChevron: false,
            onTap: () => {
              this.openInput('pass', this.passDraft);
            }
          })
        }
      }
      .width('100%')
    }
  }

  @Builder
  connectionSection() {
    SettingsSection({ title: Strings.t(K.connection) }) {
      Column() {
        SettingsOptionRow({
          title: Strings.t(K.delayTestTimeout),
          subtitle: 'local',
          value: DELAY_TEST_TIMEOUT_OPTIONS[this.delayIndex()].toString() + ' ms',
          onTap: () => {
            this.delaySheet = true;
          }
        })
        SettingsDivider()
        SettingsToggleRow({
          title: Strings.t(K.trafficUsage),
          subtitle: 'local',
          isOn: this.state.trafficStatistics,
          onToggle: (v: boolean) => {
            this.state.setTrafficStatistics(v);
            this.rev = this.rev + 1;
          }
        })
        SettingsDivider()
        SettingsToggleRow({
          title: Strings.t(K.alwaysFindProcess),
          subtitle: this.state.trafficStatistics ? 'follows ' + Strings.t(K.trafficUsage) : 'config.patch findProcessMode',
          isOn: this.state.trafficStatistics ? true : this.findProcessAlways,
          interactive: this.connected && !this.state.trafficStatistics,
          onToggle: (v: boolean) => {
            this.patchFindProcess(v);
          }
        })
        SettingsDivider()
        SettingsToggleRow({
          title: Strings.t(K.autoCloseConnections),
          subtitle: 'local',
          isOn: this.state.closeConnections,
          onToggle: (v: boolean) => {
            this.state.setCloseConnections(v);
            this.rev = this.rev + 1;
          }
        })
        SettingsDivider()
        SettingsToggleRow({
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
  removeOverrideButton(spec: OverrideKeySpec) {
    Row() {
      Glyph({ icon: $r('app.media.ic_close'), iconSize: 20, tint: this.theme.colors.onSurfaceVariant })
    }
    .width(36)
    .height(36)
    .justifyContent(FlexAlign.Center)
    .borderRadius(18)
    .onClick(() => {
      this.toggleOverride(spec);
    })
  }

  @Builder
  overrideSwitchRow(spec: OverrideKeySpec, isOn: boolean) {
    Row({ space: 4 }) {
      this.removeOverrideButton(spec)
      Column({ space: 2 }) {
        Text(overrideSpecTitle(spec))
          .fontSize(this.theme.scaled(17))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(22))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (overrideSpecHint(spec) !== '') {
          Text(overrideSpecHint(spec))
            .fontSize(this.theme.scaled(15))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(20))
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => {
        this.flipOverrideSwitch(spec, isOn);
      })

      Toggle({ type: ToggleType.Switch, isOn: isOn })
        .selectedColor(this.theme.colors.primary)
        .switchPointColor(this.theme.colors.onPrimary)
        .onChange((v: boolean) => {
          if (v !== isOn) {
            this.flipOverrideSwitch(spec, isOn);
          }
        })
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 8, right: 16, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  overrideTextRow(spec: OverrideKeySpec, value: string) {
    Row({ space: 4 }) {
      this.removeOverrideButton(spec)
      Column({ space: 2 }) {
        Text(overrideSpecTitle(spec))
          .fontSize(this.theme.scaled(17))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .lineHeight(this.theme.scaled(22))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (value !== '') {
          Text(value)
            .fontSize(this.theme.scaled(15))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .lineHeight(this.theme.scaled(20))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => {
        this.openInput('testurl', value);
      })
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 8, right: 16, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  coreSection() {
    SettingsSection({
      title: Strings.t(K.core),
      footer: Strings.t(K.generalOverrideDesc)
    }) {
      Column() {
        SettingsLinkRow({
          title: 'Hosts',
          subtitle: Object.keys(this.overrides.hosts(this.pid())).length === 0 ? Strings.t(K.none) :
            Strings.t(K.itemsCount, [Object.keys(this.overrides.hosts(this.pid())).length]),
          onTap: () => {
            Ws2Nav.open('hosts', this.profileId);
          }
        })
        SettingsDivider()
        SettingsToggleRow({
          title: Strings.t(K.appendSystemDns),
          subtitle: 'local · Recipe: append system:// to dns.nameserver',
          isOn: this.state.appendSystemDns,
          onToggle: (v: boolean) => {
            this.state.setAppendSystemDns(v);
            this.rev = this.rev + 1;
          }
        })
        ForEach(this.pickedOverrideSpecs(), (spec: OverrideKeySpec) => {
          SettingsDivider()
          if (spec.kind === FIELD_SWITCH) {
            this.overrideSwitchRow(spec, this.overrideBool(spec.key))
          } else {
            this.overrideTextRow(spec, this.overrideText(spec.key))
          }
        }, (spec: OverrideKeySpec) => this.overrideRowKey(spec))
        if (this.remainingOverrideSpecs().length > 0) {
          SettingsDivider()
          SettingsActionRow({
            title: Strings.t(K.addOverrideEntry),
            icon: $r('app.media.ic_add'),
            onTap: () => {
              this.overrideSheet = true;
            }
          })
        }
      }
      .width('100%')
    }
  }

  @Builder
  logsSection() {
    SettingsSection({
      title: Strings.t(K.logsAndDiagnostics),
      footer: Strings.t(K.logcatDesc)
    }) {
      Column() {
        SettingsToggleRow({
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
  delaySheetBody() {
    Column() {
      SettingsSection() {
        Column() {
          ForEach(DELAY_TEST_TIMEOUT_OPTIONS, (opt: number, index: number) => {
            if (index > 0) {
              SettingsDivider()
            }
            SettingsCheckRow({
              title: opt.toString() + ' ms',
              selected: DELAY_TEST_TIMEOUT_OPTIONS[this.delayIndex()] === opt,
              onTap: () => {
                this.state.setDelayTestTimeout(opt);
                this.rev = this.rev + 1;
                this.delaySheet = false;
              }
            })
          }, (opt: number) => opt.toString() + ':' + (DELAY_TEST_TIMEOUT_OPTIONS[this.delayIndex()] === opt ? '1' : '0'))
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  overrideSheetBody() {
    Column() {
      SettingsSection() {
        Column() {
          ForEach(this.remainingOverrideSpecs(), (spec: OverrideKeySpec, index: number) => {
            if (index > 0) {
              SettingsDivider()
            }
            SettingsLinkRow({
              title: overrideSpecTitle(spec),
              subtitle: overrideSpecHint(spec),
              showChevron: false,
              onTap: () => {
                this.toggleOverride(spec);
                this.overrideSheet = false;
              }
            })
          }, (spec: OverrideKeySpec) => spec.key)
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  build() {
    Stack() {
      Scroll() {
        Column() {
          this.statusLine()
          this.startupSection()
          this.requestsSection()
          this.inboundSection()
          this.connectionSection()
          this.coreSection()
          this.logsSection()
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 2, bottom: 28 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      BottomSheet({ visible: $delaySheet, title: Strings.t(K.delayTestTimeout), maxHeightRatio: 0.6 }) {
        this.delaySheetBody()
      }

      BottomSheet({ visible: $overrideSheet, title: Strings.t(K.addOverrideEntry), maxHeightRatio: 0.7 }) {
        this.overrideSheetBody()
      }

      AppDialog({
        show: $inputDialog,
        title: this.inputTitle(),
        confirmText: this.inputSaveEnabled() ? Strings.t(K.save) : '',
        cancelText: Strings.t(K.cancel),
        onConfirm: () => {
          this.confirmInput();
        }
      }) {
        Column({ space: 8 }) {
          TextInput({ text: this.inputValue, placeholder: this.inputPlaceholder() })
            .fontSize(this.theme.scaled(17))
            .fontColor(this.theme.colors.onSurface)
            .placeholderColor(withAlpha(this.theme.colors.onSurfaceVariant, 0.6))
            .backgroundColor(this.inputFill())
            .borderRadius(ThemeRadius.MD)
            .width('100%')
            .enabled(this.inputSaveEnabled())
            .onChange((v: string) => {
              this.inputValue = v;
            })
          if (!this.inputSaveEnabled()) {
            Text(Strings.t(K.coreDisconnected))
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
              .lineHeight(this.theme.scaled(18))
              .width('100%')
          }
        }
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
