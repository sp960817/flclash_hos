/**
 * MITM page (WS7) — port of FlClash v0.9.7 `views/config/mitm.dart` +
 * `mitm_certificate.dart` + `mitm_hosts.dart` + `mitm_modules.dart`:
 *
 *   - HTTPS decryption enable toggle (confirm dialog + ensure a CA exists)
 *   - certificate: subject / valid-until / SHA-256, generate / regenerate,
 *     issue for a host, copy PEM (export); HarmonyOS CA install hint
 *   - hostname list (add / remove) + mitm.validate dry run
 *   - options: skip-server-cert-verify, auto-quic-block (block QUIC), h2,
 *     decrypt-tls (decryptUntrusted), capture (options.mitmCapture)
 *   - modules: installed modules (prefs) and profile module statuses
 *     (mitm.moduleStatus), enable/disable, fetch remote files, delete,
 *     open the module editor (in-page; also registered as route
 *     'mitm_module_editor')
 *   - exchanges entry (in-page view; also registered as 'mitm_exchanges')
 *
 * State lives in MitmState (services/state/MitmState.ets, AppStore feature
 * 'mitm'); the page only mirrors it into @State on AppStore notifications.
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { Strings, K } from '../../services/Strings';
import { AppStore } from '../../services/AppStore';
import { SubPageArg } from '../../services/SubPageRegistry';
import { MitmState, ensureMitmState } from '../../services/state/MitmState';
import {
  MitmPrefs,
  MitmModuleSpec,
  MitmModuleStatus,
  MitmValidateResult
} from '../../services/models/MitmModels';
import { Card } from '../common/Card';
import { SectionHeader } from '../common/SectionHeader';
import { ListRow } from '../common/ListRow';
import { SwitchRow } from '../common/SwitchRow';
import { ActionButton } from '../common/ActionButton';
import { AppDialog } from '../common/Dialog';
import { Glyph } from '../common/Glyph';
import { MitmModuleEditorView } from './MitmModuleEditorPage';
import { MitmExchangesView } from './MitmExchangesPage';
import {
  EmptyHint,
  NoticeBanner,
  RecordWell,
  SectionCard,
  initialOf
} from '../requests/RecordsUi';

/** FlClash has no HarmonyOS CA hint key; shown next to mitmCertificateExportTip. */
const CA_INSTALL_HINT: string =
  'HarmonyOS: 设置 → 隐私与安全 → 证书管理 → 安装用户证书，选择导出的 PEM。\n' +
  'HarmonyOS: Settings → Privacy & security → Certificate management → Install user certificate.';

@Component
export struct MitmPage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;

  // in-page sub views (Shell has no sub-page -> sub-page push API; the same
  // pages are also registered as routes for the Tools hub / integration)
  @State subView: string = 'main';
  @State editorModule: string = '';
  @State exchangesConn: string = '';

  @State connected: boolean = false;
  @State mitmEnabled: boolean = false;
  @State hosts: string[] = [];
  @State modules: MitmModuleSpec[] = [];
  @State optSkipVerify: boolean = false;
  @State optBlockQuic: boolean = true;
  @State optH2: boolean = false;
  @State optDecryptUntrusted: boolean = true;
  @State optCapture: boolean = true;
  @State certLoaded: boolean = false;
  @State hasCert: boolean = false;
  @State certSubject: string = '';
  @State certFingerprint: string = '';
  @State certNotAfter: string = '';
  @State statuses: MitmModuleStatus[] = [];
  @State busy: string = '';
  @State message: string = '';
  @State messageError: boolean = false;
  @State note: string = '';
  
  @State newHost: string = '';
  @State issueHost: string = '';
  @State validateText: string = '';
  @State scriptName: string = '';
  @State scriptText: string = '';
  @State runResultText: string = '';

  @State showEnableDialog: boolean = false;
  @State showRegenDialog: boolean = false;
  @State showDeleteDialog: boolean = false;
  @State deleteTarget: string = '';
  @State showPemDialog: boolean = false;
  @State pemDialogTitle: string = '';
  @State pemDialogText: string = '';
  @State pemDialogFull: string = '';
  @State showOutputDialog: boolean = false;
  @State outputDialogTitle: string = '';
  @State outputDialogText: string = '';

  private lastPrefs: MitmPrefs | null = null;
  private lastStatuses: MitmModuleStatus[] | null = null;
  private mitm: MitmState | null = null;
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.mitm = ensureMitmState();
    this.unsub = AppStore.get().subscribe(() => {
      this.sync();
    }, ['mitm', 'core']);
    this.sync();
    this.mitm.ensureLoaded();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private sync(): void {
    const m: MitmState | null = this.mitm;
    if (m === null) {
      return;
    }
    this.connected = m.coreConnected;
    this.mitmEnabled = m.prefs.enable;
    // MitmState replaces prefs on save/rollback and statuses on query.
    if (this.lastPrefs !== m.prefs) {
      this.lastPrefs = m.prefs;
      this.hosts = m.prefs.hostname.slice();
      this.modules = m.prefs.modules.slice();
    }
    this.optSkipVerify = m.prefs.skipServerCertVerify;
    this.optBlockQuic = m.prefs.autoQuicBlock;
    this.optH2 = m.prefs.h2;
    this.optDecryptUntrusted = m.prefs.decryptUntrusted;
    this.optCapture = m.prefs.capture;
    this.certLoaded = m.certLoaded;
    const cert = m.cert;
    this.hasCert = cert !== null;
    if (cert !== null) {
      this.certSubject = cert.subject;
      this.certFingerprint = cert.fingerprint;
      this.certNotAfter = cert.notAfter;
    }
    if (this.lastStatuses !== m.moduleStatuses) {
      this.lastStatuses = m.moduleStatuses;
      this.statuses = m.moduleStatuses.slice();
    }
    this.busy = m.busy;
    this.message = m.message;
    this.messageError = m.messageError;
  }

  private copyText(text: string): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setDataSync(data);
      this.note = Strings.t(K.copySuccess);
    } catch (err) {
      this.note = 'copy failed';
    }
  }

  // ---- enable ---------------------------------------------------------------

  private onToggleEnable(value: boolean): void {
    if (value === this.mitmEnabled) {
      return;
    }
    if (value) {
      this.showEnableDialog = true;
    } else {
      void this.applyEnable(false);
    }
  }

  private async applyEnable(value: boolean): Promise<void> {
    const m: MitmState | null = this.mitm;
    if (m === null) {
      return;
    }
    await m.setEnabled(value);
    if (!m.prefs.enable && value) {
      this.note = m.message !== '' ? m.message : '';
    }
  }

  private async doGenerate(): Promise<void> {
    const m: MitmState | null = this.mitm;
    if (m !== null) {
      await m.generateCertificate();
    }
  }

  // ---- certificate ------------------------------------------------------------

  private copyPem(): void {
    const m: MitmState | null = this.mitm;
    if (m === null || m.cert === null) {
      return;
    }
    this.copyText(m.cert.pem);
  }

  private async doIssue(): Promise<void> {
    const m: MitmState | null = this.mitm;
    const host: string = this.issueHost.trim();
    if (m === null || host === '') {
      return;
    }
    try {
      const pem: string = await m.issueCertificate(host);
      this.pemDialogTitle = host;
      this.pemDialogFull = pem;
      this.pemDialogText = pem.length > 900 ? pem.substring(0, 900) + '\n…' : pem;
      this.showPemDialog = true;
    } catch (err) {
      this.note = err instanceof Error ? (err as Error).message : String(err);
    }
  }

  // ---- hosts ------------------------------------------------------------------

  private async addHostline(): Promise<void> {
    const m: MitmState | null = this.mitm;
    const line: string = this.newHost.trim();
    if (m === null || line === '') {
      return;
    }
    const ok: boolean = await m.addHost(line);
    if (ok) {
      this.newHost = '';
    }
  }

  private async validateHosts(): Promise<void> {
    const m: MitmState | null = this.mitm;
    if (m === null) {
      return;
    }
    const res: MitmValidateResult | null = await m.validateHosts();
    if (res === null) {
      this.validateText = m.message !== '' ? m.message : Strings.t(K.mitmTrustUnknown);
      return;
    }
    let text: string = 'issues: ' + res.totalIssues().toString() + ' / views: ' + res.totalViews().toString();
    for (const group of res.issues) {
      for (const issue of group.issues) {
        text += '\n' + group.list + ' #' + issue.index.toString() + ' [' + issue.kind + '] ' + issue.message;
      }
    }
    this.validateText = text;
  }

  // ---- modules ----------------------------------------------------------------

  private openEditor(name: string): void {
    this.editorModule = name;
    this.subView = 'editor';
  }

  private async runScriptByName(): Promise<void> {
    const m: MitmState | null = this.mitm;
    const name: string = this.scriptName.trim();
    if (m === null || name === '') {
      return;
    }
    const ok: boolean = await m.runScript(name);
    if (!ok) {
      this.runResultText = m.message !== '' ? m.message : Strings.t(K.mitmScriptNoOutput);
      return;
    }
    const out = m.lastScriptOutput;
    if (out === null) {
      this.runResultText = Strings.t(K.mitmScriptNoOutput);
      return;
    }
    let text: string = '';
    if (out.error !== '') {
      text += out.error;
    }
    if (out.result !== '') {
      text += (text !== '' ? '\n' : '') + out.result;
    }
    for (const log of out.logs) {
      text += (text !== '' ? '\n' : '') + log;
    }
    this.runResultText = text !== '' ? text : Strings.t(K.mitmScriptNoOutput);
    this.outputDialogTitle = name;
    this.outputDialogText = this.runResultText;
    this.showOutputDialog = true;
  }

  private statusLine(name: string): string {
    for (const st of this.statuses) {
      if (st.name === name) {
        if (st.problem !== '') {
          return 'problem: ' + st.problem;
        }
        if (st.off !== '') {
          return 'off: ' + st.off;
        }
        if (st.inForce) {
          return 'in force';
        }
        return st.enabled ? 'enabled' : 'disabled';
      }
    }
    return '';
  }

  private resourceIssueCount(name: string): number {
    for (const st of this.statuses) {
      if (st.name === name) {
        let n: number = 0;
        for (const r of st.resources) {
          if (r.state === 'missing' || r.state === 'failed') {
            n++;
          }
        }
        return n + st.refusedRules.length;
      }
    }
    return 0;
  }

  // ---- builders ---------------------------------------------------------------

  private inputBg(): string {
    return this.theme.colors.surfaceContainer;
  }

  @Builder
  certView() {
    if (this.certLoaded && this.hasCert) {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          RecordWell({ label: 'CA', wellSize: 40 })
          Column({ space: 3 }) {
            Text(this.certSubject)
              .fontSize(this.theme.scaled(15))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.onSurface)
              .fontFamily(this.theme.fontFamily)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
            Text(Strings.t(K.validUntil, [this.certNotAfter]))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Column({ space: 4 }) {
          Text('SHA-256')
            .fontSize(this.theme.scaled(11))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
          Text(this.certFingerprint)
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurface)
            .fontFamily('monospace')
            .copyOption(CopyOptions.LocalDevice)
            .maxLines(4)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding(12)
        .borderRadius(14)
        .backgroundColor(this.theme.colors.surfaceContainer)

        Row({ space: 8 }) {
          ActionButton({
            label: Strings.t(K.copy),
            variant: 'tonal',
            isEnabled: this.busy === '',
            onTap: () => {
              this.copyPem();
            }
          })
          ActionButton({
            label: Strings.t(K.regenerateCertificate),
            variant: 'destructive',
            isEnabled: this.connected && this.busy === '',
            onTap: () => {
              this.showRegenDialog = true;
            }
          })
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    } else if (this.certLoaded) {
      Column({ space: 8 }) {
        EmptyHint({
          title: Strings.t(K.mitmTrustNotGenerated),
          description: Strings.t(K.mitmNoCertificateTip)
        })
        Row() {
          ActionButton({
            label: Strings.t(K.generateCertificate),
            variant: 'filled',
            isEnabled: this.connected && this.busy === '',
            onTap: () => {
              void this.doGenerate();
            }
          })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
    } else {
      Text(this.connected ? Strings.t(K.loading) : '—')
        .fontSize(this.theme.scaled(13))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .padding({ top: 14, bottom: 14 })
        .width('100%')
    }
  }

  @Builder
  hostRow(host: string) {
    Row({ space: 8 }) {
      Text(host)
        .fontSize(this.theme.scaled(13))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily('monospace')
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Stack({ alignContent: Alignment.Center }) {
        Glyph({ icon: $r('app.media.ic_delete'), iconSize: 18, tint: this.theme.colors.outline })
      }
      .width(32)
      .height(32)
      .borderRadius(16)
      .backgroundColor(this.theme.colors.surfaceContainer)
      .onClick(() => {
        if (this.mitm !== null) {
          void (this.mitm as MitmState).removeHost(host);
        }
      })
    }
    .width('100%')
    .padding({ left: 2, right: 2, top: 6, bottom: 6 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  moduleRow(mod: MitmModuleSpec) {
    Row({ space: 8 }) {
      RecordWell({ label: initialOf(mod.name), wellSize: 36, mono: false })
      Column({ space: 2 }) {
        Text(mod.name)
          .fontSize(this.theme.scaled(15))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.statusLine(mod.name) !== '') {
          Text(this.statusLine(mod.name))
            .fontSize(this.theme.scaled(11))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => {
        this.openEditor(mod.name);
      })

      if (this.resourceIssueCount(mod.name) > 0) {
        Text(Strings.t(K.mitmResourcesFetch))
          .fontSize(this.theme.scaled(11))
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .borderRadius(12)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .onClick(() => {
            if (this.mitm !== null && this.connected && this.busy === '') {
              void (this.mitm as MitmState).fetchModuleFiles(mod.name);
            }
          })
          .opacity(this.connected && this.busy === '' ? 1 : 0.45)
      }
      Toggle({ type: ToggleType.Switch, isOn: mod.enabled })
        .selectedColor(this.theme.colors.primary)
        .switchPointColor(this.theme.colors.onPrimary)
        .enabled(this.connected && this.busy === '')
        .onChange((value: boolean) => {
          if (value !== mod.enabled && this.mitm !== null) {
            void (this.mitm as MitmState).setModuleEnabled(mod.name, value);
          }
        })
      Stack({ alignContent: Alignment.Center }) {
        Glyph({ icon: $r('app.media.ic_delete'), iconSize: 18, tint: this.theme.colors.outline })
      }
      .width(32)
      .height(32)
      .borderRadius(16)
      .onClick(() => {
        this.deleteTarget = mod.name;
        this.showDeleteDialog = true;
      })
    }
    .width('100%')
    .padding({ left: 12, right: 8, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  profileOnlyRow(st: MitmModuleStatus) {
    Row({ space: 8 }) {
      RecordWell({ label: initialOf(st.name), wellSize: 36, mono: false })
      Column({ space: 2 }) {
        Text(st.name)
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurface)
          .fontFamily(this.theme.fontFamily)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.statusLine(st.name))
          .fontSize(this.theme.scaled(11))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .maxLines(2)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  mainView() {
    Scroll() {
      Column({ space: 4 }) {
        if (!this.connected) {
          Row() {
            NoticeBanner({
              text: 'Core 未连接 / Core not connected — MITM 需要内核运行 / MITM needs a running core',
              tone: 'warning'
            })
          }
          .width('100%')
        }

        if (this.message !== '') {
          Row() {
            NoticeBanner({ text: this.message, tone: this.messageError ? 'error' : 'neutral' })
          }
          .width('100%')
          .margin({ top: 8 })
        }
        if (this.note !== '') {
          Row() {
            NoticeBanner({ text: this.note, tone: 'success' })
          }
          .width('100%')
          .margin({ top: 8 })
        }

        // ---- enable ----
        SectionHeader({ title: Strings.t(K.mitm) })
        Card({ inset: 0, cornerRadius: 18 }) {
          Column() {
            Column() {
              SwitchRow({
                title: Strings.t(K.httpsDecryption),
                subtitle: this.busy === 'apply' ? Strings.t(K.loading) : '',
                isOn: this.mitmEnabled,
                interactive: this.connected && this.busy === '',
                onToggle: (value: boolean) => {
                  this.onToggleEnable(value);
                }
              })
            }
            .width('100%')
            .padding({ left: 10, right: 10 })

            Text(Strings.t(K.mitmEnableTip))
              .fontSize(this.theme.scaled(12))
              .fontColor(this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ left: 14, right: 14, bottom: 12 })
          }
          .width('100%')
        }

        // ---- certificate ----
        SectionCard({ title: Strings.t(K.certificate) }) {
          Column() {
            Column() {
              this.certView()
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 8, bottom: 12 })

            Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5).margin({ left: 14, right: 14 })

            Column({ space: 6 }) {
              Text(Strings.t(K.mitmCertificateExportTip))
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .width('100%')
              Text(CA_INSTALL_HINT)
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .width('100%')
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })

            Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5).margin({ left: 14, right: 14 })

            Row({ space: 8 }) {
              TextInput({ text: this.issueHost, placeholder: Strings.t(K.hostname) })
                .fontSize(this.theme.scaled(14))
                .fontColor(this.theme.colors.onSurface)
                .placeholderColor(this.theme.colors.outline)
                .backgroundColor(this.inputBg())
                .borderRadius(14)
                .height(44)
                .layoutWeight(1)
                .onChange((value: string) => {
                  this.issueHost = value;
                })
              ActionButton({
                label: 'Issue',
                variant: 'tonal',
                isEnabled: this.connected && this.issueHost.trim() !== '' && this.busy === '',
                onTap: () => {
                  void this.doIssue();
                }
              })
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 10, bottom: 12 })
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
        }

        // ---- hostname list ----
        SectionCard({ title: Strings.t(K.hostname) }) {
          Column() {
            Row({ space: 8 }) {
              TextInput({ text: this.newHost, placeholder: Strings.t(K.hostname) })
                .fontSize(this.theme.scaled(14))
                .fontColor(this.theme.colors.onSurface)
                .placeholderColor(this.theme.colors.outline)
                .backgroundColor(this.inputBg())
                .borderRadius(14)
                .height(44)
                .layoutWeight(1)
                .onChange((value: string) => {
                  this.newHost = value;
                })
              ActionButton({
                label: Strings.t(K.add),
                variant: 'tonal',
                isEnabled: this.connected && this.busy === '' && this.newHost.trim() !== '',
                onTap: () => {
                  void this.addHostline();
                }
              })
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 10, bottom: 6 })
            .alignItems(VerticalAlign.Center)

            if (this.hosts.length === 0) {
              Text(Strings.t(K.none))
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .width('100%')
                .padding({ left: 16, right: 14, top: 6, bottom: 10 })
            } else {
              Column() {
                ForEach(this.hosts, (host: string) => {
                  this.hostRow(host)
                }, (host: string) => host)
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 0, bottom: 4 })
            }
            Row({ space: 8 }) {
              ActionButton({
                label: Strings.t(K.status),
                variant: 'text',
                isEnabled: this.connected && this.busy === '',
                onTap: () => {
                  void this.validateHosts();
                }
              })
            }
            .width('100%')
            .padding({ left: 10, right: 14, bottom: 6 })
            if (this.validateText !== '') {
              Column() {
                Text(this.validateText)
                  .fontSize(this.theme.scaled(12))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily('monospace')
                  .width('100%')
                  .padding(12)
                  .borderRadius(14)
                  .backgroundColor(this.theme.colors.surfaceContainer)
              }
              .width('100%')
              .padding({ left: 14, right: 14, bottom: 12 })
            }
          }
          .width('100%')
        }

        // ---- options ----
        SectionCard({ title: Strings.t(K.options) }) {
          Column() {
            Column() {
              SwitchRow({
                title: Strings.t(K.skipServerCertVerify),
                isOn: this.optSkipVerify,
                interactive: this.connected && this.busy === '',
                onToggle: (value: boolean) => {
                  if (this.mitm !== null) {
                    void (this.mitm as MitmState).setOption('skipVerify', value);
                  }
                }
              })
              SwitchRow({
                title: Strings.t(K.blockQuic),
                isOn: this.optBlockQuic,
                interactive: this.connected && this.busy === '',
                onToggle: (value: boolean) => {
                  if (this.mitm !== null) {
                    void (this.mitm as MitmState).setOption('blockQuic', value);
                  }
                }
              })
              SwitchRow({
                title: Strings.t(K.http2),
                isOn: this.optH2,
                interactive: this.connected && this.busy === '',
                onToggle: (value: boolean) => {
                  if (this.mitm !== null) {
                    void (this.mitm as MitmState).setOption('h2', value);
                  }
                }
              })
              SwitchRow({
                title: Strings.t(K.decryptUntrusted),
                isOn: this.optDecryptUntrusted,
                interactive: this.connected && this.busy === '',
                onToggle: (value: boolean) => {
                  if (this.mitm !== null) {
                    void (this.mitm as MitmState).setOption('decryptUntrusted', value);
                  }
                }
              })
              SwitchRow({
                title: Strings.t(K.httpCapture),
                isOn: this.optCapture,
                interactive: this.connected && this.busy === '',
                onToggle: (value: boolean) => {
                  if (this.mitm !== null) {
                    void (this.mitm as MitmState).setOption('capture', value);
                  }
                }
              })
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          }
          .width('100%')
        }

        // ---- modules ----
        SectionHeader({
          title: Strings.t(K.mitmModules),
          action: Strings.t(K.mitmNewModule),
          onAction: () => {
            this.openEditor('');
          }
        })
        Card({ inset: 0, cornerRadius: 18 }) {
          Column() {
            if (this.modules.length === 0) {
              Text(Strings.t(K.none))
                .fontSize(this.theme.scaled(13))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .width('100%')
                .padding({ left: 16, right: 14, top: 12, bottom: 12 })
            }
            ForEach(this.modules, (mod: MitmModuleSpec) => {
              this.moduleRow(mod)
            }, (mod: MitmModuleSpec) => mod.name + mod.enabled + mod.path)

            ForEach(this.profileOnlyStatuses(), (st: MitmModuleStatus) => {
              this.profileOnlyRow(st)
            }, (st: MitmModuleStatus) => 'status-' + st.name)

            Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5).margin({ left: 14, right: 14 })

            Column({ space: 6 }) {
              Text(Strings.t(K.mitmRunScript))
                .fontSize(this.theme.scaled(12))
                .fontColor(this.theme.colors.onSurfaceVariant)
                .fontFamily(this.theme.fontFamily)
                .width('100%')
              Row({ space: 8 }) {
                TextInput({ text: this.scriptName, placeholder: Strings.t(K.mitmRunScript) })
                  .fontSize(this.theme.scaled(14))
                  .fontColor(this.theme.colors.onSurface)
                  .placeholderColor(this.theme.colors.outline)
                  .backgroundColor(this.inputBg())
                  .borderRadius(14)
                  .height(44)
                  .layoutWeight(1)
                  .onChange((value: string) => {
                    this.scriptName = value;
                  })
                ActionButton({
                  label: Strings.t(K.mitmRunScript),
                  variant: 'tonal',
                  isEnabled: this.connected && this.busy === '' && this.scriptName.trim() !== '',
                  onTap: () => {
                    void this.runScriptByName();
                  }
                })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              if (this.runResultText !== '') {
                Text(this.runResultText)
                  .fontSize(this.theme.scaled(12))
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily('monospace')
                  .maxLines(6)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                  .padding(12)
                  .borderRadius(14)
                  .backgroundColor(this.theme.colors.surfaceContainer)
              }
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 10, bottom: 12 })
          }
          .width('100%')
        }

        // ---- exchanges entry ----
        SectionHeader({ title: Strings.t(K.httpRequests) })
        Card({ inset: 4, cornerRadius: 18 }) {
          ListRow({
            title: Strings.t(K.httpRequests),
            subtitle: Strings.t(K.mitmTrustChecking),
            icon: $r('app.media.ic_requests'),
            onTap: () => {
              this.exchangesConn = '';
              this.subView = 'exchanges';
            }
          })
        }

        Blank().height(24)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 4 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  private profileOnlyStatuses(): MitmModuleStatus[] {
    const out: MitmModuleStatus[] = [];
    for (const st of this.statuses) {
      let known: boolean = false;
      for (const mod of this.modules) {
        if (mod.name === st.name) {
          known = true;
          break;
        }
      }
      if (!known) {
        out.push(st);
      }
    }
    return out;
  }

  build() {
    Stack() {
      if (this.subView === 'editor') {
        MitmModuleEditorView({
          moduleName: this.editorModule,
          onBack: () => {
            this.subView = 'main';
          }
        })
      } else if (this.subView === 'exchanges') {
        MitmExchangesView({
          connectionParam: this.exchangesConn,
          onBack: () => {
            this.subView = 'main';
          }
        })
      } else {
        this.mainView()
      }

      AppDialog({
        show: $showEnableDialog,
        title: Strings.t(K.httpsDecryption),
        message: Strings.t(K.mitmEnableTip),
        confirmText: Strings.t(K.confirm),
        cancelText: Strings.t(K.cancel),
        onConfirm: () => {
          void this.applyEnable(true);
        }
      })

      AppDialog({
        show: $showRegenDialog,
        title: Strings.t(K.regenerateCertificate),
        message: Strings.t(K.regenerateCertificateTip),
        confirmText: Strings.t(K.regenerateCertificate),
        cancelText: Strings.t(K.cancel),
        destructive: true,
        onConfirm: () => {
          void this.doGenerate();
        }
      })

      AppDialog({
        show: $showDeleteDialog,
        title: Strings.t(K.delete),
        message: this.deleteTarget + ' — ' + Strings.t(K.deleteTip, [Strings.t(K.mitmModule)]),
        confirmText: Strings.t(K.delete),
        cancelText: Strings.t(K.cancel),
        destructive: true,
        onConfirm: () => {
          const target: string = this.deleteTarget;
          this.deleteTarget = '';
          if (this.mitm !== null && target !== '') {
            void (this.mitm as MitmState).deleteModule(target);
          }
        }
      })

      AppDialog({
        show: $showPemDialog,
        title: this.pemDialogTitle,
        message: this.pemDialogText,
        confirmText: Strings.t(K.copy),
        cancelText: Strings.t(K.cancel),
        onConfirm: () => {
          this.copyText(this.pemDialogFull);
        }
      })

      AppDialog({
        show: $showOutputDialog,
        title: this.outputDialogTitle,
        message: this.outputDialogText,
        confirmText: Strings.t(K.copy),
        cancelText: Strings.t(K.cancel),
        onConfirm: () => {
          this.copyText(this.outputDialogText);
        }
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}

@Builder
export function mitmPageBuilder(_arg: SubPageArg) {
  MitmPage()
}
