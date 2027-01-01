/**
 * MitmState — reactive MITM state (WS7), registered as AppStore feature 'mitm'.
 *
 * Holds: the locally persisted MitmPrefs (enable / capture / hostname / options /
 * installed modules), the CA info (mitm.certificate), the profile's module
 * statuses (mitm.moduleStatus), busy/message flags and the last script output.
 * Exchanges and the module editor keep their own page-local state.
 *
 * Every preference mutation is saved to `<filesDir>/mitm-prefs.json` and, while
 * the core is connected, applied with a compose recipe over the active profile
 * (MitmApi.applyPrefs). On failure the previous prefs are restored.
 *
 * On core connect: loads the CA + module statuses and, when MITM is enabled in
 * prefs, re-applies the recipe (the extension takes the core over with a fresh
 * config.apply of the whole profile, which drops a previously set recipe).
 */
import { AppStore } from '../AppStore';
import { ConcordCore } from '../ConcordCore';
import { FeatureHost, FeatureState } from './FeatureState';
import { MitmApi, MitmStore } from '../MitmApi';
import {
  MitmCertificateInfo,
  MitmModuleSpec,
  MitmModuleStatus,
  MitmPrefs,
  MitmScriptOutput,
  MitmValidateResult,
  cloneMitmPrefs
} from '../models/MitmModels';

function errorText(err: Object): string {
  if (err instanceof Error) {
    return (err as Error).message;
  }
  return String(err);
}

export class MitmState extends FeatureState {
  readonly key: string = 'mitm';
  private session: number = 0;
  private host: FeatureHost | null = null;

  filesDir: string = '';
  coreConnected: boolean = false;

  /** User-set `mitm` section (persisted in mitm-prefs.json). */
  prefs: MitmPrefs = new MitmPrefs();
  cert: MitmCertificateInfo | null = null;
  certLoaded: boolean = false;
  /** Modules the profile in force names (mitm.moduleStatus). */
  moduleStatuses: MitmModuleStatus[] = [];
  statusLoaded: boolean = false;

  /** Non-empty while a request is in flight ('cert' | 'generate' | 'apply' | 'status' | 'script'). */
  busy: string = '';
  message: string = '';
  messageError: boolean = false;

  lastScriptName: string = '';
  lastScriptOutput: MitmScriptOutput | null = null;

  attach(host: FeatureHost): void {
    this.host = host;
    this.filesDir = host.filesDir;
    this.prefs = MitmStore.loadPrefs(host.filesDir);
    this.coreConnected = host.core.isConnected();
  }

  onCoreConnected(): void {
    this.coreConnected = true;
    if (this.filesDir === '' && this.host !== null) {
      this.filesDir = this.host.filesDir;
      this.prefs = MitmStore.loadPrefs(this.filesDir);
    }
    void this.restore(++this.session);
  }

  private async restore(session: number): Promise<void> {
    // Applying preferences already refreshes module status. Serialize startup
    // reads so a certificate reply cannot clear the busy flag during apply.
    if (this.prefs.enable) {
      await this.applyOnly();
    }
    if (session === this.session && !this.certLoaded) {
      await this.refreshCertificate();
    }
    if (session === this.session && !this.statusLoaded) {
      await this.refreshModuleStatus();
    }
  }

  onCoreDisconnected(): void {
    this.session++;
    this.coreConnected = false;
    this.busy = '';
    this.certLoaded = false;
    this.statusLoaded = false;
    this.cert = null;
    this.moduleStatuses = [];
    this.notify();
  }

  dispose(): void {
    this.host = null;
    this.onCoreDisconnected();
  }

  private notify(): void {
    if (this.host !== null) {
      this.host.requestRender('mitm');
    }
  }

  private setMessage(text: string, isError: boolean): void {
    this.message = text;
    this.messageError = isError;
  }

  private live(): boolean {
    const connected: boolean = ConcordCore.get().isConnected();
    this.coreConnected = connected;
    return connected;
  }

  // ---- load / refresh -------------------------------------------------------

  /** Called when the MITM page opens: fetch what is not loaded yet. */
  ensureLoaded(): void {
    if (!this.live()) {
      this.notify();
      return;
    }
    if (!this.certLoaded && this.busy === '') {
      void this.refreshCertificate();
    }
    if (!this.statusLoaded && this.busy === '') {
      void this.refreshModuleStatus();
    }
  }

  async refreshCertificate(): Promise<void> {
    if (!this.live()) {
      this.certLoaded = false;
      this.notify();
      return;
    }
    const session = this.session;
    this.busy = 'cert';
    this.notify();
    try {
      const cert = await MitmApi.certificate();
      if (session !== this.session) {
        return;
      }
      this.cert = cert;
      this.certLoaded = true;
    } catch (err) {
      if (session !== this.session) {
        return;
      }
      this.certLoaded = false;
      this.setMessage(errorText(err), true);
    } finally {
      if (session === this.session) {
        this.busy = '';
        this.notify();
      }
    }
  }

  /** mitm.generateCertificate (also used before enabling when no CA exists). */
  async generateCertificate(): Promise<boolean> {
    if (!this.live()) {
      this.setMessage('core not connected', true);
      this.notify();
      return false;
    }
    const session = this.session;
    this.busy = 'generate';
    this.notify();
    try {
      const cert: MitmCertificateInfo | null = await MitmApi.generateCertificate();
      if (session !== this.session) {
        return false;
      }
      if (cert === null) {
        this.setMessage('mitm.generateCertificate returned no certificate', true);
        return false;
      }
      this.cert = cert;
      this.certLoaded = true;
      this.setMessage('', false);
      return true;
    } catch (err) {
      if (session !== this.session) {
        return false;
      }
      this.setMessage(errorText(err), true);
      return false;
    } finally {
      if (session === this.session) {
        this.busy = '';
        this.notify();
      }
    }
  }

  /** mitm.issueCertificate {host} -> PEM (throws on RPC error). */
  async issueCertificate(host: string): Promise<string> {
    return await MitmApi.issueCertificate(host);
  }

  /** mitm.moduleStatus */
  async refreshModuleStatus(): Promise<void> {
    if (!this.live()) {
      this.notify();
      return;
    }
    const session = this.session;
    this.busy = 'status';
    this.notify();
    try {
      const list = await MitmApi.moduleStatus();
      if (session !== this.session) {
        return;
      }
      this.moduleStatuses = list.modules;
      this.statusLoaded = true;
    } catch (err) {
      if (session !== this.session) {
        return;
      }
      this.setMessage(errorText(err), true);
    } finally {
      if (session === this.session) {
        this.busy = '';
        this.notify();
      }
    }
  }

  /** Status of a module by spec name, or null. */
  statusOf(name: string): MitmModuleStatus | null {
    for (const st of this.moduleStatuses) {
      if (st.name === name) {
        return st;
      }
    }
    return null;
  }

  // ---- prefs mutation + apply ----------------------------------------------

  /**
   * Re-applies the `mitm` recipe when MITM is enabled. Call after
   * AppStore.applyProfile / a profile switch: `config.apply source.whole`
   * replaces the recipe in force, so the core would run without MITM until
   * the recipe is applied again.
   */
  async reapplyIfEnabled(): Promise<void> {
    if (this.prefs.enable) {
      await this.applyOnly();
    }
  }

  private async applyOnly(): Promise<boolean> {
    if (!this.live()) {
      return false;
    }
    const session = this.session;
    this.busy = 'apply';
    this.notify();
    try {
      await MitmApi.applyPrefs(this.prefs);
      if (session !== this.session) {
        return false;
      }
      this.setMessage('', false);
      try {
        const list = await MitmApi.moduleStatus();
        if (session !== this.session) {
          return false;
        }
        this.moduleStatuses = list.modules;
        this.statusLoaded = true;
      } catch (inner) {
        // status refresh is best effort
      }
      return true;
    } catch (err) {
      if (session !== this.session) {
        return false;
      }
      this.setMessage(errorText(err), true);
      return false;
    } finally {
      if (session === this.session) {
        this.busy = '';
        this.notify();
      }
    }
  }

  private save(): void {
    if (this.filesDir === '' && this.host !== null) {
      this.filesDir = this.host.filesDir;
    }
    MitmStore.savePrefs(this.filesDir, this.prefs);
  }

  /** Saves `next`, applies when connected; restores the previous prefs on failure. */
  private async commit(next: MitmPrefs): Promise<boolean> {
    const prev: MitmPrefs = cloneMitmPrefs(this.prefs);
    this.prefs = cloneMitmPrefs(next);
    this.save();
    this.notify();
    if (!this.live()) {
      return true;
    }
    const session = this.session;
    const ok: boolean = await this.applyOnly();
    if (session !== this.session) {
      return false;
    }
    if (!ok) {
      this.prefs = prev;
      this.save();
      this.notify();
    }
    return ok;
  }

  /** HTTPS decryption on/off. Turning on ensures a CA exists first (FlClash MitmEnableItem). */
  async setEnabled(value: boolean): Promise<boolean> {
    if (value === this.prefs.enable) {
      return true;
    }
    if (value) {
      if (!this.certLoaded && this.live()) {
        await this.refreshCertificate();
      }
      if (this.cert === null) {
        const made: boolean = await this.generateCertificate();
        if (!made) {
          return false;
        }
      }
    }
    const next: MitmPrefs = cloneMitmPrefs(this.prefs);
    next.enable = value;
    return await this.commit(next);
  }

  /** Options: 'skipVerify' | 'blockQuic' | 'h2' | 'decryptUntrusted' | 'capture'. */
  async setCaptureEntries(limit: number): Promise<boolean> {
    const next = cloneMitmPrefs(this.prefs);
    next.captureEntries = limit;
    return await this.commit(next);
  }

  async setOption(option: string, value: boolean): Promise<boolean> {
    const next: MitmPrefs = cloneMitmPrefs(this.prefs);
    if (option === 'skipVerify') {
      next.skipServerCertVerify = value;
    } else if (option === 'blockQuic') {
      next.autoQuicBlock = value;
    } else if (option === 'h2') {
      next.h2 = value;
    } else if (option === 'decryptUntrusted') {
      next.decryptUntrusted = value;
    } else if (option === 'capture') {
      next.capture = value;
    } else {
      return false;
    }
    return await this.commit(next);
  }

  /** Adds one hostname line (trimmed); returns false when empty or duplicate. */
  async addHost(line: string): Promise<boolean> {
    const host: string = line.trim();
    if (host === '' || host.indexOf(' ') >= 0 || host.indexOf('\t') >= 0 || host.indexOf('\n') >= 0) {
      this.setMessage('invalid hostname', true);
      this.notify();
      return false;
    }
    if (this.prefs.hostname.indexOf(host) >= 0) {
      return true;
    }
    const next: MitmPrefs = cloneMitmPrefs(this.prefs);
    next.hostname.push(host);
    return await this.commit(next);
  }

  async removeHost(line: string): Promise<boolean> {
    const next: MitmPrefs = cloneMitmPrefs(this.prefs);
    const idx: number = next.hostname.indexOf(line);
    if (idx < 0) {
      return true;
    }
    next.hostname.splice(idx, 1);
    return await this.commit(next);
  }

  /** mitm.validate on the current hostname/options section (dry run, no apply). */
  async validateHosts(): Promise<MitmValidateResult | null> {
    if (!this.live()) {
      return null;
    }
    try {
      const section: Record<string, Object> = {};
      section['enable'] = true;
      section['hostname'] = this.prefs.hostname.slice();
      section['skip-server-cert-verify'] = this.prefs.skipServerCertVerify;
      section['auto-quic-block'] = this.prefs.autoQuicBlock;
      section['h2'] = this.prefs.h2;
      return await MitmApi.validate(section);
    } catch (err) {
      this.setMessage(errorText(err), true);
      this.notify();
      return null;
    }
  }

  // ---- modules ----------------------------------------------------------------

  /** mitm.fetchModule {name} then status refresh. */
  async fetchModuleFiles(name: string): Promise<boolean> {
    if (!this.live()) {
      return false;
    }
    const session = this.session;
    this.busy = 'apply';
    this.notify();
    try {
      await MitmApi.fetchModule(name);
      if (session !== this.session) {
        return false;
      }
      const list = await MitmApi.moduleStatus();
      if (session !== this.session) {
        return false;
      }
      this.moduleStatuses = list.modules;
      this.statusLoaded = true;
      return true;
    } catch (err) {
      if (session !== this.session) {
        return false;
      }
      this.setMessage(errorText(err), true);
      return false;
    } finally {
      if (session === this.session) {
        this.busy = '';
        this.notify();
      }
    }
  }

  /** Writes the module file and registers/updates its spec (enabled). */
  async saveModule(name: string, text: string): Promise<boolean> {
    const trimmedName: string = name.trim();
    if (trimmedName === '') {
      this.setMessage('module name is empty', true);
      this.notify();
      return false;
    }
    const path: string = MitmStore.writeModule(this.filesDir, trimmedName, text);
    if (path === '') {
      this.setMessage('could not write module file', true);
      this.notify();
      return false;
    }
    const next: MitmPrefs = cloneMitmPrefs(this.prefs);
    const existing: MitmModuleSpec | null = MitmApi.findModule(next, trimmedName);
    if (existing !== null) {
      existing.path = path;
      existing.enabled = true;
    } else {
      const spec: MitmModuleSpec = new MitmModuleSpec();
      spec.name = trimmedName;
      spec.path = path;
      spec.enabled = true;
      next.modules.push(spec);
    }
    return await this.commit(next);
  }

  async setModuleEnabled(name: string, enabled: boolean): Promise<boolean> {
    const next: MitmPrefs = cloneMitmPrefs(this.prefs);
    const spec: MitmModuleSpec | null = MitmApi.findModule(next, name);
    if (spec === null) {
      return false;
    }
    spec.enabled = enabled;
    return await this.commit(next);
  }

  async deleteModule(name: string): Promise<boolean> {
    const next: MitmPrefs = cloneMitmPrefs(this.prefs);
    const spec: MitmModuleSpec | null = MitmApi.findModule(next, name);
    if (spec === null) {
      return true;
    }
    const path: string = spec.path;
    next.modules = next.modules.filter((m: MitmModuleSpec) => m.name !== name);
    const ok: boolean = await this.commit(next);
    if (ok) {
      MitmStore.deleteModuleFile(this.filesDir, path);
    }
    return ok;
  }

  // ---- scripts ----------------------------------------------------------------

  /** mitm.runScript {name}; result kept in lastScriptOutput for the page dialog. */
  async runScript(name: string): Promise<boolean> {
    if (!this.live()) {
      return false;
    }
    const session = this.session;
    this.busy = 'script';
    this.lastScriptName = name;
    this.notify();
    try {
      const output = await MitmApi.runScript(name);
      if (session !== this.session) {
        return false;
      }
      this.lastScriptOutput = output;
      return true;
    } catch (err) {
      if (session !== this.session) {
        return false;
      }
      this.setMessage(errorText(err), true);
      return false;
    } finally {
      if (session === this.session) {
        this.busy = '';
        this.notify();
      }
    }
  }
}

/** Returns the registered MitmState, registering one on first use. */
export function ensureMitmState(): MitmState {
  const store: AppStore = AppStore.get();
  const existing = store.getFeature('mitm');
  if (existing !== null && existing instanceof MitmState) {
    return existing as MitmState;
  }
  const state: MitmState = new MitmState();
  store.registerFeature(state);
  return state;
}
