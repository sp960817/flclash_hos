import { dnsServers, dnsExit, withExit, renameDns } from '../../services/ProfileDns';
/**
 * Custom profile builder — port of FlClash v0.9.7 `views/profiles/custom/*`
 * (proxies, proxy groups, rules, providers, dialers) into one ArkUI page that
 * emits a Clash/mihomo profile YAML and saves it as a new local profile.
 *
 * Steps:
 *  - Proxies: add / edit / delete nodes (ss, vmess, vless, trojan, socks5, http,
 *    hysteria2, tuic); import share links via `convert.decodeLinks`; validate
 *    via `validate.proxies`; export links via `convert.encodeLinks`.
 *  - Groups: select / url-test / fallback / load-balance / relay groups with
 *    member picker (proxies, groups, built-ins) and proxy-provider `use:`.
 *  - Rules: added rules with the same rule editor as RuleFormPage (presets are
 *    available on the rule_form route).
 *  - Providers: proxy-providers and rule-providers (http / file / inline).
 *  - Dialers: per-proxy `dialer-proxy`, `interface-name`, `routing-mark`, `mptcp`
 *    written straight into the proxy definition.
 *  - Preview: generated YAML + Save (`EditorApi.saveCustomProfile(name, yaml)`).
 *
 * Simplified vs FlClash: no override editor, no per-field schema
 * completion, dialer loops are not detected, provider payload editing is a
 * plain text list; custom proxies added from links keep their decoded fields.
 */
import { ThemeManager, ThemeSnapshot } from '../../services/ThemeManager';
import { FormIconButton } from '../form/FormIconButton';
import { K, Strings } from '../../services/Strings';
import {
  CustomDialerDef,
  CustomGroupDef,
  CustomProfileDraft,
  CustomProviderDef,
  CustomProxyDef,
  PROXY_GROUP_KINDS,
  RuleDef
} from '../../services/models/EditorModels';
import { CustomProfileSession, nextEditorId } from '../../services/state/EditorState';
import { EditorApi } from '../../services/EditorApi';
import { ProfilesState } from '../../services/state/ProfilesState';
import { ProfileItem } from '../../services/Models';
import { GroupIcon } from '../proxies/GroupIcon';
import { GroupIconPicker } from './GroupIconPicker';
import { Card } from '../common/Card';
import { ActionButton } from '../common/ActionButton';
import { RuleEditor } from '../editor/RuleFormPage';
import { PROFILE_CARD_RADIUS, PROFILE_INPUT_RADIUS } from '../profiles/ProfileTheme';

const PROXY_TYPES: string[] = ['ss', 'vmess', 'vless', 'trojan', 'socks5', 'http', 'hysteria2', 'tuic'];
const PROVIDER_TYPES: string[] = ['http', 'file', 'inline'];
const RULE_BEHAVIORS: string[] = ['classical', 'domain', 'ipcidr'];
const RULE_FORMATS: string[] = ['yaml', 'text', 'mrs'];
const STEP_KEYS: string[] = ['proxies', 'groups', 'rules', 'providers', 'dns', 'dialers', 'preview'];

@Component
export struct CustomProfilePage {
  @StorageProp('theme') theme: ThemeSnapshot = ThemeManager.defaultSnapshot();
  @StorageProp('l10nRevision') l10nRevision: number = 0;
  /** Route param (`custom_profile`): existing profile id to edit, '' = new profile. */
  @Prop profileId: string = '';

  @State draft: CustomProfileDraft = new CustomProfileDraft();
  /** Id of the profile being edited ('' = saving creates one new profile). */
  @State editingId: string = '';
  @State step: string = 'proxies';
  @State message: string = '';
  @State busy: boolean = false;
  @State issueText: string = '';

  // proxy form
  @State proxyEditing: boolean = false;
  @State proxyIndex: number = -1;
  @State fName: string = '';
  @State fType: string = 'ss';
  @State fServer: string = '';
  @State fPort: string = '';
  @State fCipher: string = '';
  @State fPassword: string = '';
  @State fUuid: string = '';
  @State fAlterId: string = '0';
  @State fNetwork: string = 'tcp';
  @State fSni: string = '';
  @State fPath: string = '';
  @State fTls: boolean = false;
  @State fSkipCert: boolean = false;
  @State fUdp: boolean = false;

  // link import
  @State linkOpen: boolean = false;
  @State linkText: string = '';
  @State shareText: string = '';
  @State formError: string = '';

  // group form
  @State groupEditing: boolean = false;
  @State groupIndex: number = -1;
  @State pickingIcon: boolean = false;
  @State gIcon: string = '';
  @State gName: string = '';
  @State gType: string = 'select';
  @State gMembers: string[] = [];
  @State gUse: string[] = [];
  @State gUrl: string = 'http://www.gstatic.com/generate_204';
  @State gInterval: string = '300';

  // rule editor (reuses RuleEditor)
  @State ruleEditing: boolean = false;
  @State ruleIndex: number = -1;
  @State ruleInitial: RuleDef | null = null;

  // provider form
  @State providerEditing: boolean = false;
  @State providerKind: string = 'proxy';
  @State providerIndex: number = -1;
  @State pName: string = '';
  @State pType: string = 'http';
  @State pBehavior: string = 'classical';
  @State pFormat: string = 'yaml';
  @State pUrl: string = '';
  @State pPath: string = '';
  @State pInterval: string = '86400';
  @State pProxy: string = '';
  @State pPayload: string = '';

  // dialer form
  @State dialerEditing: boolean = false;
  @State dProxy: string = '';
  @State dDialerProxy: string = '';
  @State dInterface: string = '';
  @State dRoutingMark: string = '';
  @State dMptcp: boolean = false;

  aboutToAppear(): void {
    if (this.profileId !== '') {
      this.editingId = this.profileId;
      const pending: CustomProfileDraft | null = CustomProfileSession.peek();
      if (pending !== null && pending.id === this.profileId) {
        // keep in-progress edits for the same profile
        this.draft = pending;
        return;
      }
      this.draft = this.loadDraftFromProfile(this.profileId);
      CustomProfileSession.setDraft(this.draft.clone());
      return;
    }
    const pending: CustomProfileDraft | null = CustomProfileSession.peek();
    if (pending !== null && pending.id !== '') {
      // a draft belonging to an edited profile must never leak into a new profile
      CustomProfileSession.clear();
    }
    this.editingId = '';
    this.draft = CustomProfileSession.ensureDraft(false);
  }

  /** Reads the existing profile file and parses its YAML back into the builder draft. */
  private loadDraftFromProfile(id: string): CustomProfileDraft {
    const state: ProfilesState = ProfilesState.ensure();
    const item: ProfileItem | undefined = state.find(id);
    const draft: CustomProfileDraft = new CustomProfileDraft();
    draft.id = id;
    if (item === undefined) {
      this.message = 'profile not found';
      return draft;
    }
    const text: string = state.readProfileText(id);
    const parsed: CustomProfileDraft = text.trim() !== ''
      ? EditorApi.parseProfileYaml(text) : new CustomProfileDraft();
    if (text.trim() === '') {
      parsed.parseError = true;
      this.message = Strings.current() === 'zh' ? '配置为空或无法读取' : 'Profile is empty or unreadable';
    }
    parsed.id = id;
    parsed.name = item.name;
    return parsed;
  }

  // ---- draft helpers --------------------------------------------------------

  private setDraft(next: CustomProfileDraft): void {
    this.draft = next;
    CustomProfileSession.setDraft(next.clone());
  }

  private draftClone(): CustomProfileDraft {
    return this.draft.clone();
  }

  private reserved(name: string): boolean {
    return ['DIRECT', 'REJECT', 'REJECT-DROP', 'REJECT-IMG', 'REJECT-TINYGIF', 'PASS', 'COMPATIBLE', 'GLOBAL']
      .includes(name.toUpperCase());
  }

  private renameExit(next: CustomProfileDraft, old: string, name: string): void {
    if (old === name || old === '') {
      return;
    }
    for (const group of next.groups) {
      group.members = group.members.map((member: string) => member === old ? name : member);
    }
    for (const rule of next.rules) {
      if (rule.target === old) {
        rule.target = name;
      }
    }
    for (const provider of next.proxyProviders.concat(next.ruleProviders)) {
      if (provider.proxy === old) {
        provider.proxy = name;
      }
    }
    for (const proxy of next.proxies) {
      if (proxy.getString('dialer-proxy') === old) {
        proxy.set('dialer-proxy', name);
      }
    }
    for (const dialer of next.dialers) {
      if (dialer.proxy === old) {
        dialer.proxy = name;
      }
      if (dialer.dialerProxy === old) {
        dialer.dialerProxy = name;
      }
    }
    renameDns(next.dns, old, name);
  }

  private proxyNames(skipIndex: number = -1): string[] {
    const out: string[] = [];
    for (let i = 0; i < this.draft.proxies.length; i++) {
      if (i !== skipIndex) {
        const n: string = this.draft.proxies[i].name();
        if (n !== '') {
          out.push(n);
        }
      }
    }
    return out;
  }

  private groupNames(skipIndex: number = -1): string[] {
    const out: string[] = [];
    for (let i = 0; i < this.draft.groups.length; i++) {
      if (i !== skipIndex && this.draft.groups[i].name !== '') {
        out.push(this.draft.groups[i].name);
      }
    }
    return out;
  }

  private providerNames(kind: string, skipIndex: number = -1): string[] {
    const list: CustomProviderDef[] = kind === 'rule' ? this.draft.ruleProviders : this.draft.proxyProviders;
    const out: string[] = [];
    for (let i = 0; i < list.length; i++) {
      if (i !== skipIndex && list[i].name !== '') {
        out.push(list[i].name);
      }
    }
    return out;
  }

  private ruleTargets(): string[] {
    const out: string[] = [];
    const groups: string[] = this.groupNames();
    for (let i = 0; i < groups.length; i++) {
      out.push(groups[i]);
    }
    const proxies: string[] = this.proxyNames();
    for (let i = 0; i < proxies.length; i++) {
      out.push(proxies[i]);
    }
    return out;
  }

  private memberCandidates(): string[] {
    const out: string[] = ['DIRECT', 'REJECT', 'GLOBAL'];
    const proxies: string[] = this.proxyNames();
    for (let i = 0; i < proxies.length; i++) {
      if (out.indexOf(proxies[i]) < 0) {
        out.push(proxies[i]);
      }
    }
    const groups: string[] = this.groupNames(this.groupIndex);
    for (let i = 0; i < groups.length; i++) {
      if (out.indexOf(groups[i]) < 0) {
        out.push(groups[i]);
      }
    }
    return out;
  }

  private dialerCandidates(): string[] {
    const out: string[] = [''];
    const groups: string[] = this.groupNames();
    for (let i = 0; i < groups.length; i++) {
      if (out.indexOf(groups[i]) < 0) {
        out.push(groups[i]);
      }
    }
    const proxies: string[] = this.proxyNames();
    for (let i = 0; i < proxies.length; i++) {
      if (out.indexOf(proxies[i]) < 0) {
        out.push(proxies[i]);
      }
    }
    return out;
  }

  private toggle(list: string[], value: string): string[] {
    const next: string[] = list.slice();
    const idx: number = next.indexOf(value);
    if (idx >= 0) {
      next.splice(idx, 1);
    } else {
      next.push(value);
    }
    return next;
  }

  // ---- proxy form -----------------------------------------------------------

  private needsCipher(type: string): boolean {
    return type === 'ss';
  }

  private needsUuid(type: string): boolean {
    return type === 'vmess' || type === 'vless' || type === 'tuic';
  }

  private needsPassword(type: string): boolean {
    return type !== 'vmess' && type !== 'vless';
  }

  private needsAlterId(type: string): boolean {
    return type === 'vmess';
  }

  private proxySpecificSection(type: string): boolean {
    return type === 'ss' || type === 'vmess' || type === 'vless' || type === 'trojan' ||
      type === 'socks5' || type === 'http' || type === 'hysteria2' || type === 'tuic';
  }

  private startAddProxy(): void {
    this.proxyIndex = -1;
    this.fName = '';
    this.fType = 'ss';
    this.fServer = '';
    this.fPort = '';
    this.fCipher = '';
    this.fPassword = '';
    this.fUuid = '';
    this.fAlterId = '0';
    this.fNetwork = 'tcp';
    this.fSni = '';
    this.fPath = '';
    this.fTls = false;
    this.fSkipCert = false;
    this.fUdp = false;
    this.formError = '';
    this.proxyEditing = true;
  }

  private startEditProxy(index: number): void {
    const def: CustomProxyDef = this.draft.proxies[index];
    this.proxyIndex = index;
    this.fName = def.name();
    this.fType = def.type() === '' ? 'ss' : def.type();
    this.fServer = def.server();
    this.fPort = def.port();
    this.fCipher = def.getString('cipher');
    this.fPassword = def.getString('password');
    this.fUuid = def.getString('uuid');
    this.fAlterId = def.getNumber('alterId', 0).toString();
    this.fNetwork = def.getString('network') === '' ? 'tcp' : def.getString('network');
    const sni: string = def.getString('servername') !== '' ? def.getString('servername') : def.getString('sni');
    this.fSni = sni;
    this.fPath = def.getString('path');
    this.fTls = def.getString('tls') === 'true';
    this.fSkipCert = def.getString('skip-cert-verify') === 'true';
    this.fUdp = def.getString('udp') === 'true';
    this.formError = '';
    this.proxyEditing = true;
  }

  private buildProxyFromForm(index: number): CustomProxyDef {
    const def: CustomProxyDef = index >= 0 ? this.draft.proxies[index].clone() : new CustomProxyDef();
    if (index < 0 || def.id === '') {
      def.id = nextEditorId('proxy');
    }
    const type: string = this.fType;
    const portNum: number = Number(this.fPort.trim());
    def.set('name', this.fName.trim());
    def.set('type', type);
    def.set('server', this.fServer.trim());
    def.set('port', portNum);
    def.set('udp', this.fUdp);
    if (this.needsCipher(type)) {
      def.set('cipher', this.fCipher.trim());
    }
    if (this.needsUuid(type)) {
      def.set('uuid', this.fUuid.trim());
    }
    if (this.needsPassword(type)) {
      def.set('password', this.fPassword);
    }
    if (this.needsAlterId(type)) {
      def.set('alterId', Number(this.fAlterId.trim() === '' ? '0' : this.fAlterId.trim()));
    }
    if (this.fNetwork.trim() !== '' && this.fNetwork.trim() !== 'tcp' && type !== 'ss') {
      def.set('network', this.fNetwork.trim());
    }
    if (this.fTls && type !== 'ss' && type !== 'socks5' && type !== 'http') {
      def.set('tls', true);
    }
    if (this.fSni.trim() !== '') {
      if (type === 'vmess' || type === 'vless') {
        def.set('servername', this.fSni.trim());
      } else {
        def.set('sni', this.fSni.trim());
      }
    }
    if (this.fSkipCert && type !== 'ss' && type !== 'socks5' && type !== 'http') {
      def.set('skip-cert-verify', true);
    }
    if (this.fPath.trim() !== '' && this.fNetwork.trim() === 'ws') {
      const ws: Record<string, Object> = {};
      ws['path'] = this.fPath.trim();
      def.set('ws-opts', ws);
    }
    return def;
  }

  private submitProxy(): void {
    const name: string = this.fName.trim();
    const portNum: number = Number(this.fPort.trim());
    if (name === '') {
      this.formError = Strings.t(K.emptyTip, [Strings.t(K.nameKey)]);
      return;
    }
    if (this.reserved(name) || this.groupNames().includes(name) || this.proxyNames(this.proxyIndex).indexOf(name) >= 0) {
      this.formError = Strings.t(K.existsTip, [Strings.t(K.nameKey)]);
      return;
    }
    if (this.fServer.trim() === '') {
      this.formError = Strings.t(K.emptyTip, [Strings.t(K.server)]);
      return;
    }
    if (!isFinite(portNum) || portNum <= 0 || portNum > 65535 || Math.floor(portNum) !== portNum) {
      this.formError = Strings.t(K.emptyTip, [Strings.t(K.port)]);
      return;
    }
    if (this.needsCipher(this.fType) && this.fCipher.trim() === '') {
      this.formError = Strings.t(K.emptyTip, [Strings.t(K.cipher)]);
      return;
    }
    if (this.needsUuid(this.fType) && this.fUuid.trim() === '') {
      this.formError = Strings.t(K.emptyTip, ['UUID']);
      return;
    }
    if (this.needsPassword(this.fType) && this.fPassword === '') {
      this.formError = Strings.t(K.emptyTip, [Strings.t(K.password)]);
      return;
    }
    const next: CustomProfileDraft = this.draftClone();
    const def: CustomProxyDef = this.buildProxyFromForm(this.proxyIndex);
    if (this.proxyIndex >= 0 && this.proxyIndex < next.proxies.length) {
      next.proxies[this.proxyIndex] = def;
      this.renameExit(next, this.draft.proxies[this.proxyIndex].name(), name);
    } else {
      next.proxies.push(def);
    }
    this.setDraft(next);
    this.proxyEditing = false;
    this.formError = '';
  }

  private deleteProxy(index: number): void {
    const next: CustomProfileDraft = this.draftClone();
    next.proxies.splice(index, 1);
    this.setDraft(next);
  }

  private async validateProxies(): Promise<void> {
    if (this.draft.proxies.length === 0) {
      this.issueText = Strings.t(K.nullTip, [Strings.t(K.proxies)]);
      return;
    }
    this.busy = true;
    this.issueText = '';
    try {
      const issues: Map<number, string> = await EditorApi.validateDraftProxies(this.draft);
      const lines: string[] = [];
      issues.forEach((msg: string, idx: number) => {
        const name: string = idx < this.draft.proxies.length ? this.draft.proxies[idx].name() : '#';
        lines.push(name + ': ' + msg);
      });
      this.issueText = lines.length === 0 ? 'validate.proxies: OK' : lines.join('\n');
    } catch (err) {
      this.issueText = 'validate.proxies unavailable (core not connected)';
    }
    this.busy = false;
  }

  private async exportLinks(): Promise<void> {
    if (this.draft.proxies.length === 0) {
      this.shareText = '';
      return;
    }
    this.busy = true;
    try {
      const links: string[] = await EditorApi.encodeDraftLinks(this.draft);
      this.shareText = links.join('\n');
      this.message = links.length === 0 ? 'convert.encodeLinks returned no links' : '';
    } catch (err) {
      this.shareText = '';
      this.message = 'convert.encodeLinks unavailable (core not connected)';
    }
    this.busy = false;
  }

  private async importLinks(): Promise<void> {
    const text: string = this.linkText.trim();
    if (text === '') {
      this.formError = Strings.t(K.emptyTip, ['Links']);
      return;
    }
    this.busy = true;
    this.formError = '';
    try {
      const defs: CustomProxyDef[] = await EditorApi.decodeLinkText(text);
      if (defs.length === 0) {
        this.formError = 'No proxy recognised in those lines';
      } else {
        const next: CustomProfileDraft = this.draftClone();
        const used = this.proxyNames().concat(this.groupNames());
        for (const def of defs) {
          const baseName = def.name().trim() || 'Proxy';
          let name = baseName;
          let suffix = 2;
          while (this.reserved(name) || used.includes(name)) {
            name = baseName + '-' + suffix.toString();
            suffix++;
          }
          used.push(name);
          def.set('name', name);
          next.proxies.push(def);
        }
        this.setDraft(next);
        this.linkOpen = false;
        this.linkText = '';
      }
    } catch (err) {
      this.formError = err instanceof Error ? err.message : 'Unable to decode share links';
    }
    this.busy = false;
  }

  // ---- group form -----------------------------------------------------------

  private startAddGroup(): void {
    this.groupIndex = -1;
    this.gIcon = '';
    this.gName = '';
    this.gType = 'select';
    this.gMembers = [];
    this.gUse = [];
    this.gUrl = 'http://www.gstatic.com/generate_204';
    this.gInterval = '300';
    this.formError = '';
    this.groupEditing = true;
  }

  private startEditGroup(index: number): void {
    const g: CustomGroupDef = this.draft.groups[index];
    this.groupIndex = index;
    this.gIcon = g.icon;
    this.gName = g.name;
    this.gType = g.type;
    this.gMembers = g.members.slice();
    this.gUse = g.use.slice();
    this.gUrl = g.url;
    this.gInterval = g.interval.toString();
    this.formError = '';
    this.groupEditing = true;
  }

  private submitGroup(): void {
    const name: string = this.gName.trim();
    if (name === '') {
      this.formError = Strings.t(K.emptyTip, [Strings.t(K.nameKey)]);
      return;
    }
    if (this.reserved(name) || this.proxyNames().includes(name) || this.groupNames(this.groupIndex).indexOf(name) >= 0) {
      this.formError = Strings.t(K.existsTip, [Strings.t(K.nameKey)]);
      return;
    }
    const existing: CustomGroupDef | null = this.groupIndex >= 0 ? this.draft.groups[this.groupIndex] : null;
    const autoMembers: boolean = existing !== null && (existing.extraFields.get('include-all') === true ||
      existing.extraFields.get('include-all-proxies') === true || existing.extraFields.get('include-all-providers') === true);
    if (!autoMembers && this.gMembers.length === 0 && this.gUse.length === 0) {
      this.formError = Strings.t(K.emptyTip, [Strings.t(K.proxyGroup)]);
      return;
    }
    const interval: number = Number(this.gInterval.trim());
    const next: CustomProfileDraft = this.draftClone();
    const g: CustomGroupDef = this.groupIndex >= 0 ? next.groups[this.groupIndex].clone() : new CustomGroupDef();
    g.icon = this.gIcon.trim();
    g.name = name;
    g.type = this.gType;
    g.members = this.gMembers.slice();
    g.use = this.gUse.slice();
    g.url = this.gUrl.trim();
    g.interval = this.gInterval.trim() !== '' && isFinite(interval) && interval >= 0 ? Math.floor(interval) : 300;
    if (this.groupIndex >= 0 && this.groupIndex < next.groups.length) {
      next.groups[this.groupIndex] = g;
      this.renameExit(next, this.draft.groups[this.groupIndex].name, name);
    } else {
      next.groups.push(g);
    }
    this.setDraft(next);
    this.groupEditing = false;
    this.formError = '';
  }

  private deleteGroup(index: number): void {
    const next: CustomProfileDraft = this.draftClone();
    next.groups.splice(index, 1);
    this.setDraft(next);
  }

  // ---- rules ----------------------------------------------------------------

  private startAddRule(): void {
    this.ruleIndex = -1;
    this.ruleInitial = null;
    this.ruleEditing = true;
  }

  private startEditRule(index: number): void {
    this.ruleIndex = index;
    this.ruleInitial = this.draft.rules[index].clone();
    this.ruleEditing = true;
  }

  private commitRule(rule: RuleDef): void {
    const next: CustomProfileDraft = this.draftClone();
    if (this.ruleIndex >= 0 && this.ruleIndex < next.rules.length) {
      next.rules[this.ruleIndex] = rule;
    } else {
      next.rules.push(rule);
    }
    this.setDraft(next);
    this.ruleEditing = false;
    this.ruleInitial = null;
  }

  private deleteRule(index: number): void {
    const next: CustomProfileDraft = this.draftClone();
    next.rules.splice(index, 1);
    this.setDraft(next);
  }

  // ---- provider form --------------------------------------------------------

  private startAddProvider(kind: string): void {
    this.providerKind = kind;
    this.providerIndex = -1;
    this.pName = '';
    this.pType = 'http';
    this.pBehavior = 'classical';
    this.pFormat = 'yaml';
    this.pUrl = '';
    this.pPath = '';
    this.pInterval = '86400';
    this.pProxy = '';
    this.pPayload = '';
    this.formError = '';
    this.providerEditing = true;
  }

  private startEditProvider(kind: string, index: number): void {
    const list: CustomProviderDef[] = kind === 'rule' ? this.draft.ruleProviders : this.draft.proxyProviders;
    const p: CustomProviderDef = list[index];
    this.providerKind = kind;
    this.providerIndex = index;
    this.pName = p.name;
    this.pType = p.type;
    this.pBehavior = p.behavior;
    this.pFormat = p.format;
    this.pUrl = p.url;
    this.pPath = p.path;
    this.pInterval = p.interval.toString();
    this.pProxy = p.proxy;
    this.pPayload = p.payload.join('\n');
    this.formError = '';
    this.providerEditing = true;
  }

  private submitProvider(): void {
    const name: string = this.pName.trim();
    if (name === '') {
      this.formError = Strings.t(K.emptyTip, [Strings.t(K.nameKey)]);
      return;
    }
    if (this.providerNames(this.providerKind, this.providerIndex).indexOf(name) >= 0) {
      this.formError = Strings.t(K.existsTip, [Strings.t(K.nameKey)]);
      return;
    }
    if (this.pType !== 'inline' && this.pUrl.trim() === '' && this.pPath.trim() === '') {
      this.formError = 'Provider needs a URL or path (or use inline)';
      return;
    }
    const payloadLines: string[] = [];
    const raw: string[] = this.pPayload.split('\n');
    for (let i = 0; i < raw.length; i++) {
      const line: string = raw[i].trim();
      if (line !== '') {
        payloadLines.push(line);
      }
    }
    if (this.pType === 'inline' && payloadLines.length === 0) {
      this.formError = 'Inline provider needs a payload (one entry per line)';
      return;
    }
    const interval: number = Number(this.pInterval.trim());
    const next: CustomProfileDraft = this.draftClone();
    const list: CustomProviderDef[] = this.providerKind === 'rule' ? next.ruleProviders : next.proxyProviders;
    const p: CustomProviderDef = this.providerIndex >= 0 ? list[this.providerIndex].clone() : new CustomProviderDef();
    p.kind = this.providerKind;
    p.name = name;
    p.type = this.pType;
    p.behavior = this.pBehavior;
    p.format = this.pFormat;
    p.url = this.pUrl.trim();
    p.path = this.pPath.trim();
    p.interval = isFinite(interval) && interval > 0 ? Math.floor(interval) : 86400;
    p.proxy = this.pProxy.trim();
    p.payload = payloadLines;
    if (this.providerIndex >= 0 && this.providerIndex < list.length) {
      list[this.providerIndex] = p;
    } else {
      list.push(p);
    }
    this.setDraft(next);
    this.providerEditing = false;
    this.formError = '';
  }

  private deleteProvider(kind: string, index: number): void {
    const next: CustomProfileDraft = this.draftClone();
    const list: CustomProviderDef[] = kind === 'rule' ? next.ruleProviders : next.proxyProviders;
    list.splice(index, 1);
    this.setDraft(next);
  }

  // ---- dialer form ----------------------------------------------------------

  private dialerOf(proxyName: string): CustomDialerDef | null {
    for (let i = 0; i < this.draft.dialers.length; i++) {
      if (this.draft.dialers[i].proxy === proxyName) {
        return this.draft.dialers[i];
      }
    }
    return null;
  }

  private startEditDialer(proxyName: string): void {
    const d: CustomDialerDef | null = this.dialerOf(proxyName);
    this.dProxy = proxyName;
    this.dDialerProxy = d !== null ? d.dialerProxy : '';
    this.dInterface = d !== null ? d.interfaceName : '';
    this.dRoutingMark = d !== null && d.routingMark > 0 ? d.routingMark.toString() : '';
    this.dMptcp = d !== null ? d.mptcp : false;
    this.formError = '';
    this.dialerEditing = true;
  }

  private submitDialer(): void {
    const next: CustomProfileDraft = this.draftClone();
    const mark: number = Number(this.dRoutingMark.trim());
    const d: CustomDialerDef = new CustomDialerDef();
    d.proxy = this.dProxy;
    d.dialerProxy = this.dDialerProxy;
    d.interfaceName = this.dInterface.trim();
    d.routingMark = isFinite(mark) && mark > 0 ? Math.floor(mark) : 0;
    d.mptcp = this.dMptcp;
    let replaced: boolean = false;
    for (let i = 0; i < next.dialers.length; i++) {
      if (next.dialers[i].proxy === this.dProxy) {
        next.dialers[i] = d;
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      next.dialers.push(d);
    }
    this.setDraft(next);
    this.dialerEditing = false;
  }

  @State dnsAddress: string = '';
  @State dnsKind: string = 'nameserver';
  @State dnsOutbound: string = '';
  @State dnsIndex: number = -1;

  private servers(kind: string): string[] {
    if (kind === 'geosite:cn') {
      const policy = this.draft.dns['nameserver-policy'] as Record<string, Object>;
      return policy ? dnsServers(policy[kind]) : [];
    }
    return dnsServers(this.draft.dns[kind]);
  }

  private changeServer(index: number, server: string): void {
    const next = this.draftClone();
    const list = this.servers(this.dnsKind);
    if (server === '') {
      list.splice(index, 1);
    } else if (index < 0) {
      list.push(server);
    } else {
      list[index] = server;
    }
    if (this.dnsKind === 'geosite:cn') {
      let policy: Record<string, Object> = next.dns['nameserver-policy'] as Record<string, Object> ?? {};
      if (list.length) {
        policy[this.dnsKind] = list;
      } else {
        const kept: Record<string, Object> = {};
        for (const key of Object.keys(policy)) {
          if (key !== this.dnsKind) {
            kept[key] = policy[key];
          }
        }
        policy = kept;
      }
      next.dns['nameserver-policy'] = policy;
    } else {
      next.dns[this.dnsKind] = list;
    }
    if (next.dns['enable'] === undefined) {
      next.dns['enable'] = true;
    }
    this.setDraft(next);
    this.dnsIndex = -1;
    this.dnsAddress = '';
    this.dnsOutbound = '';
  }

  @Builder
  dnsStep() {
    Column({ space: 14 }) {
      Row() {
        Text('DNS').layoutWeight(1).fontColor(this.theme.colors.onSurface)
        Toggle({ type: ToggleType.Switch, isOn: this.draft.dns['enable'] === true })
          .onChange((on: boolean) => {
            const next = this.draftClone();
            next.dns['enable'] = on;
            this.setDraft(next);
          })
      }
      Text(Strings.current() === 'zh' ? '中国域名使用 geosite:cn，其余域名使用 nameserver。' :
        'Use geosite:cn for China and nameserver for other domains.')
        .fontSize(14).fontColor(this.theme.colors.onSurfaceVariant)
      Select([{ value: 'nameserver' }, { value: 'geosite:cn' }, { value: 'proxy-server-nameserver' },
        { value: 'direct-nameserver' }, { value: 'fallback' }, { value: 'default-nameserver' }])
        .value(this.dnsKind).onSelect((_i: number, kind: string) => {
          this.dnsKind = kind;
          this.dnsIndex = -1;
          this.dnsAddress = '';
          this.dnsOutbound = '';
        })
      ForEach(this.servers(this.dnsKind), (server: string, i: number) => {
        Row({ space: 8 }) {
          Text(server).layoutWeight(1).fontColor(this.theme.colors.onSurface)
            .onClick(() => {
              this.dnsIndex = i;
              this.dnsAddress = server;
              this.dnsOutbound = dnsExit(server);
            })
          Button('−').onClick(() => { this.changeServer(i, ''); })
        }
      }, (server: string, i: number) => this.dnsKind + ':' + i.toString() + server)
      TextInput({ text: this.dnsAddress, placeholder: 'https://dns.example/dns-query' })
        .onChange((value: string) => { this.dnsAddress = value; })
      if (this.dnsKind !== 'default-nameserver') {
        Select(['', 'DIRECT'].concat(this.groupNames(), this.proxyNames())
          .filter((item: string) => !/[&=]/.test(item))
          .map((item: string): SelectOption => { return { value: item || '—' }; }))
          .value(this.dnsOutbound || '—')
          .onSelect((i: number, value: string) => { this.dnsOutbound = i === 0 ? '' : value; })
      }
      Button(this.dnsIndex < 0 ? '+' : Strings.t(K.save)).enabled(this.dnsAddress.trim() !== '')
        .onClick(() => {
          try {
            this.changeServer(this.dnsIndex, withExit(this.dnsAddress.trim(), this.dnsOutbound));
          } catch (err) {
            this.getUIContext().showAlertDialog({ message: String(err) });
          }
        })
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
  }

  // ---- save -----------------------------------------------------------------

  private saveProfile(): void {
    if (this.draft.parseError) {
      this.message = 'Unsupported YAML. Use the text editor to avoid losing configuration.';
      return;
    }
    const name: string = this.draft.name.trim();
    if (name === '') {
      this.message = Strings.t(K.profileNameNullValidationDesc);
      return;
    }
    const yaml: string = EditorApi.buildProfileYaml(this.draft);
    if (yaml === '') {
      this.message = Strings.t(K.noData);
      return;
    }
    const state: ProfilesState = ProfilesState.ensure();
    if (this.editingId !== '' && state.find(this.editingId) !== undefined) {
      // D-1: edit → write the YAML back to the same profile path + meta, no new profile
      const ok: boolean = state.writeProfileContent(this.editingId, name, yaml);
      this.message = ok ? 'Saved profile: ' + name : 'Save failed';
      return;
    }
    // D-1: new → create exactly one profile (no stub), then keep editing that one
    const id: string = state.createCustomProfile(name, yaml);
    if (id !== '') {
      this.editingId = id;
      const next: CustomProfileDraft = this.draft.clone();
      next.id = id;
      this.draft = next;
      CustomProfileSession.setDraft(next.clone());
      this.message = 'Saved profile: ' + name;
    } else {
      this.message = 'Profile store not ready';
    }
  }

  // ---- reusable builders ----------------------------------------------------

  @Builder
  textField(label: string, value: string, placeholder: string, numeric: boolean,
    onText: (v: string) => void) {
    Column({ space: 6 }) {
      Text(label)
        .fontSize(this.theme.scaled(12))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
      TextInput({ text: value, placeholder: placeholder })
        .type(numeric ? InputType.Number : InputType.Normal)
        .height(44)
        .fontSize(this.theme.scaled(14))
        .fontColor(this.theme.colors.onSurface)
        .placeholderColor(this.theme.colors.outline)
        .backgroundColor(this.theme.colors.surfaceContainer)
        .borderRadius(PROFILE_INPUT_RADIUS)
        .padding({ left: 12, right: 12 })
        .onChange((v: string) => {
          onText(v);
        })
    }
    .width('100%')
  }

  @Builder
  choiceRow(label: string, options: string[], selected: string, onPick: (v: string) => void) {
    Column({ space: 6 }) {
      Text(label)
        .fontSize(this.theme.scaled(12))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
      Scroll() {
        Row({ space: 8 }) {
          ForEach(options, (opt: string) => {
            Button(opt === '' ? Strings.t(K.none) : opt)
              .accessibilitySelected(opt === selected)
              .fontSize(this.theme.scaled(13))
              .fontWeight(FontWeight.Medium)
              .fontColor(opt === selected ? this.theme.colors.onPrimary : this.theme.colors.onSurfaceVariant)
              .fontFamily(this.theme.fontFamily)
              .padding({ left: 14, right: 14, top: 7, bottom: 7 })
              .borderRadius(18)
              .backgroundColor(opt === selected ? this.theme.colors.primary
                : this.theme.colors.surfaceContainerHigh)
              .onClick(() => {
                onPick(opt);
              })
          }, (opt: string) => opt + (opt === selected ? ':1' : ':0'))
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  multiChoice(title: string, options: string[], selected: string[], onToggle: (v: string) => void) {
    Column({ space: 6 }) {
      Text(title + ' (' + selected.length.toString() + ' selected)')
        .fontSize(this.theme.scaled(12))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
      Scroll() {
        Column({ space: 4 }) {
          ForEach(options, (opt: string) => {
            Row({ space: 10 }) {
              Checkbox()
                .select(selected.indexOf(opt) >= 0)
                .selectedColor(this.theme.colors.primary)
                .width(20)
                .height(20)
                .hitTestBehavior(HitTestMode.None)
                .focusable(false)
                .accessibilityLevel('no')
              Text(opt)
                .fontSize(this.theme.scaled(14))
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 9, bottom: 9 })
            .borderRadius(10)
            .backgroundColor(selected.indexOf(opt) >= 0 ? this.theme.colors.primaryContainer
              : this.theme.colors.surfaceContainer)
            .accessibilityGroup(true)
            .accessibilitySelected(selected.indexOf(opt) >= 0)
            .onClick(() => {
              onToggle(opt);
            })
          }, (opt: string) => opt + (selected.indexOf(opt) >= 0 ? ':1' : ':0'))
        }
        .width('100%')
      }
      .width('100%')
      .scrollBar(BarState.Off)
      .constraintSize({ maxHeight: 180 })
    }
    .width('100%')
  }

  @Builder
  switchLine(title: string, value: boolean, onToggle: (v: boolean) => void) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(this.theme.scaled(15))
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: value })
        .selectedColor(this.theme.colors.primary)
        .switchPointColor(this.theme.colors.onPrimary)
        .onChange((v: boolean) => {
          onToggle(v);
        })
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
  }

  @Builder
  stepChip(key: string, label: string) {
    Button(label)
      .fontSize(this.theme.scaled(13))
      .fontWeight(this.step === key ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.step === key ? this.theme.colors.onPrimary : this.theme.colors.onSurfaceVariant)
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .borderRadius(18)
      .backgroundColor(this.step === key ? this.theme.colors.primary : this.theme.colors.surfaceContainer)
      .onClick(() => {
        this.step = key;
        this.message = '';
      })
  }

  private stepLabel(key: string): string {
    if (key === 'proxies') {
      return Strings.t(K.proxies);
    }
    if (key === 'groups') {
      return Strings.t(K.proxyGroup);
    }
    if (key === 'rules') {
      return Strings.t(K.rules);
    }
    if (key === 'providers') {
      return Strings.t(K.providers);
    }
    if (key === 'dns') {
      return 'DNS';
    }
    if (key === 'dialers') {
      return 'Dialers';
    }
    return Strings.t(K.preview);
  }

  // ---- full-screen sub-views ------------------------------------------------

  @Builder
  subHeader(title: string, onBack: () => void) {
    Row({ space: 4 }) {
      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.chevron_backward')).fontSize(24).fontColor([this.theme.colors.onSurface])
      }
      .width(44)
      .height(44)
      .padding(0)
      .backgroundColor(Color.Transparent)
      .accessibilityText(Strings.t(K.close))
      .onClick(() => {
        onBack();
      })
      Text(title)
        .fontSize(this.theme.scaled(20))
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme.colors.onSurface)
        .fontFamily(this.theme.fontFamily)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ left: 8, right: 16, top: 6, bottom: 6 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  proxyFormView() {
    Column() {
      this.subHeader(this.proxyIndex >= 0 ? Strings.t(K.editProxy) : Strings.t(K.addCustomProxy), () => {
        this.proxyEditing = false;
      })
      Scroll() {
        Column({ space: 12 }) {
          Card({ inset: 14, cornerRadius: PROFILE_CARD_RADIUS }) {
            Column({ space: 14 }) {
              this.textField(Strings.t(K.nameKey), this.fName, '', false, (v: string) => {
                this.fName = v;
              })
              this.choiceRow(Strings.t('Type'), PROXY_TYPES, this.fType, (v: string) => {
                this.fType = v;
              })
              this.textField(Strings.t(K.server), this.fServer, 'example.com', false, (v: string) => {
                this.fServer = v;
              })
              this.textField(Strings.t(K.port), this.fPort, '443', true, (v: string) => {
                this.fPort = v;
              })
              if (this.needsCipher(this.fType)) {
                this.textField(Strings.t(K.cipher), this.fCipher, 'aes-128-gcm', false, (v: string) => {
                  this.fCipher = v;
                })
              }
              if (this.needsUuid(this.fType)) {
                this.textField('UUID', this.fUuid, '', false, (v: string) => {
                  this.fUuid = v;
                })
              }
              if (this.needsPassword(this.fType)) {
                this.textField(Strings.t(K.password), this.fPassword, '', false, (v: string) => {
                  this.fPassword = v;
                })
              }
              if (this.needsAlterId(this.fType)) {
                this.textField('AlterId', this.fAlterId, '0', true, (v: string) => {
                  this.fAlterId = v;
                })
              }
              if (this.fType !== 'ss' && this.fType !== 'socks5' && this.fType !== 'http') {
                this.choiceRow(Strings.t(K.network), ['tcp', 'ws', 'grpc', 'h2'], this.fNetwork, (v: string) => {
                  this.fNetwork = v;
                })
                this.textField('SNI', this.fSni, 'example.com', false, (v: string) => {
                  this.fSni = v;
                })
                if (this.fNetwork === 'ws') {
                  this.textField('WS path', this.fPath, '/', false, (v: string) => {
                    this.fPath = v;
                  })
                }
                this.switchLine('TLS', this.fTls, (v: boolean) => {
                  this.fTls = v;
                })
                this.switchLine(Strings.t(K.skipCertVerify), this.fSkipCert, (v: boolean) => {
                  this.fSkipCert = v;
                })
              }
              this.switchLine('UDP', this.fUdp, (v: boolean) => {
                this.fUdp = v;
              })
            }
            .width('100%')
          }
          if (this.formError !== '') {
            Text(this.formError)
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .borderRadius(14)
              .backgroundColor(this.theme.colors.surfaceContainer)
          }
          // ActionButton `stretch` is width('100%'); inside a multi-button Row it pushes
          // every sibling off-screen, so stretch is dropped and each button is centered
          // in its own weighted cell (same fix as DisclaimerPage consent bar).
          Row({ space: 10 }) {
            Row() {
              ActionButton({
                label: Strings.t(K.cancel),
                variant: 'tonal',
                onTap: () => {
                  this.proxyEditing = false;
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            Row() {
              ActionButton({
                label: Strings.t(K.save),
                variant: 'filled',
                onTap: () => {
                  this.submitProxy();
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  linkImportView() {
    Column() {
      this.subHeader('Import links', () => {
        this.linkOpen = false;
      })
      Scroll() {
        Column({ space: 10 }) {
          Text('Paste share links, one per line (ss://, vmess://, vless://, trojan://, …). Decoded through convert.decodeLinks.')
            .fontSize(this.theme.scaled(13))
            .fontColor(this.theme.colors.onSurfaceVariant)
            .fontFamily(this.theme.fontFamily)
            .width('100%')
            .padding({ left: 4, right: 4 })
          Card({ inset: 12, cornerRadius: PROFILE_CARD_RADIUS, fill: 'container' }) {
            TextArea({ text: this.linkText, placeholder: 'ss://…' })
              .height(180)
              .fontSize(13)
              .fontFamily('monospace')
              .fontColor(this.theme.colors.onSurface)
              .placeholderColor(this.theme.colors.outline)
              .backgroundColor(this.theme.colors.surface)
              .borderRadius(PROFILE_INPUT_RADIUS)
              .padding(10)
              .onChange((v: string) => {
                this.linkText = v;
              })
          }
          if (this.formError !== '') {
            Text(this.formError)
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .borderRadius(14)
              .backgroundColor(this.theme.colors.surfaceContainer)
          }
          Row({ space: 10 }) {
            Row() {
              ActionButton({
                label: Strings.t(K.cancel),
                variant: 'tonal',
                onTap: () => {
                  this.linkOpen = false;
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            Row() {
              ActionButton({
                label: 'Import',
                variant: 'filled',
                isEnabled: !this.busy,
                onTap: () => {
                  this.importLinks();
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  groupFormView() {
    Column() {
      this.subHeader(this.groupIndex >= 0 ? Strings.t(K.editProxyGroup) : Strings.t(K.addProxyGroup), () => {
        this.groupEditing = false;
      })
      Scroll() {
        Column({ space: 12 }) {
          Card({ inset: 14, cornerRadius: PROFILE_CARD_RADIUS }) {
            Column({ space: 14 }) {
              this.textField(Strings.t(K.nameKey), this.gName, '', false, (v: string) => {
                this.gName = v;
              })
              Row({ space: 10 }) {
                Text(Strings.t(K.icon))
                  .fontSize(this.theme.scaled(15))
                  .fontColor(this.theme.colors.onSurface)
                  .fontFamily(this.theme.fontFamily)
                  .layoutWeight(1)
                GroupIcon({ src: this.gIcon, groupName: this.gName, boxSize: 36 })
                SymbolGlyph($r('sys.symbol.chevron_forward')).fontSize(20).fontColor([this.theme.colors.outline])
              }
              .width('100%')
              .height(48)
              .padding({ left: 10, right: 10 })
              .borderRadius(PROFILE_INPUT_RADIUS)
              .backgroundColor(this.theme.colors.surfaceContainer)
              .onClick(() => {
                this.pickingIcon = true;
              })
              this.choiceRow(Strings.t('Type'), PROXY_GROUP_KINDS, this.gType, (v: string) => {
                this.gType = v;
              })
              if (this.gType === 'url-test' || this.gType === 'fallback' || this.gType === 'load-balance') {
                this.textField(Strings.t(K.url), this.gUrl, 'http://www.gstatic.com/generate_204', false,
                  (v: string) => {
                    this.gUrl = v;
                  })
                this.textField(Strings.t(K.interval), this.gInterval, '300', true, (v: string) => {
                  this.gInterval = v;
                })
              }
              this.multiChoice('members', this.memberCandidates(), this.gMembers, (v: string) => {
                this.gMembers = this.toggle(this.gMembers, v);
              })
              this.multiChoice('use proxy providers', this.providerNames('proxy'), this.gUse, (v: string) => {
                this.gUse = this.toggle(this.gUse, v);
              })
            }
            .width('100%')
          }
          if (this.formError !== '') {
            Text(this.formError)
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .borderRadius(14)
              .backgroundColor(this.theme.colors.surfaceContainer)
          }
          Row({ space: 10 }) {
            Row() {
              ActionButton({
                label: Strings.t(K.cancel),
                variant: 'tonal',
                onTap: () => {
                  this.groupEditing = false;
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            Row() {
              ActionButton({
                label: Strings.t(K.save),
                variant: 'filled',
                onTap: () => {
                  this.submitGroup();
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  ruleFormView() {
    Column() {
      this.subHeader(this.ruleIndex >= 0 ? Strings.t(K.editRule) : Strings.t(K.addRule), () => {
        this.ruleEditing = false;
        this.ruleInitial = null;
      })
      Scroll() {
        Column() {
          RuleEditor({
            targets: this.ruleTargets(),
            initial: this.ruleInitial,
            onCommit: (rule: RuleDef) => {
              this.commitRule(rule);
            },
            onCancel: () => {
              this.ruleEditing = false;
              this.ruleInitial = null;
            }
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  providerFormView() {
    Column() {
      this.subHeader((this.providerIndex >= 0 ? Strings.t(K.edit) : Strings.t(K.add)) + ' · ' +
        (this.providerKind === 'rule' ? Strings.t(K.ruleProviders) : Strings.t(K.proxyProviders)), () => {
        this.providerEditing = false;
      })
      Scroll() {
        Column({ space: 12 }) {
          Card({ inset: 14, cornerRadius: PROFILE_CARD_RADIUS }) {
            Column({ space: 14 }) {
              this.textField(Strings.t(K.nameKey), this.pName, '', false, (v: string) => {
                this.pName = v;
              })
              this.choiceRow(Strings.t('Type'), PROVIDER_TYPES, this.pType, (v: string) => {
                this.pType = v;
              })
              if (this.providerKind === 'rule') {
                this.choiceRow('behavior', RULE_BEHAVIORS, this.pBehavior, (v: string) => {
                  this.pBehavior = v;
                })
                this.choiceRow('format', RULE_FORMATS, this.pFormat, (v: string) => {
                  this.pFormat = v;
                })
              }
              if (this.pType === 'inline') {
                Text('payload (one entry per line)')
                  .fontSize(this.theme.scaled(12))
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme.colors.onSurfaceVariant)
                  .fontFamily(this.theme.fontFamily)
                  .width('100%')
                TextArea({ text: this.pPayload, placeholder: 'DOMAIN-SUFFIX,example.com' })
                  .height(120)
                  .fontSize(13)
                  .fontFamily('monospace')
                  .fontColor(this.theme.colors.onSurface)
                  .placeholderColor(this.theme.colors.outline)
                  .backgroundColor(this.theme.colors.surfaceContainer)
                  .borderRadius(PROFILE_INPUT_RADIUS)
                  .padding(10)
                  .onChange((v: string) => {
                    this.pPayload = v;
                  })
              } else {
                this.textField(Strings.t(K.url), this.pUrl, 'https://example.com/provider.yaml', false,
                  (v: string) => {
                    this.pUrl = v;
                  })
                this.textField('Path', this.pPath, './providers/name.yaml', false, (v: string) => {
                  this.pPath = v;
                })
                if (this.pType === 'http') {
                  this.textField(Strings.t(K.interval), this.pInterval, '86400', true, (v: string) => {
                    this.pInterval = v;
                  })
                }
              }
              this.textField(Strings.t(K.proxyNode) + ' (proxy / group)', this.pProxy, '', false, (v: string) => {
                this.pProxy = v;
              })
            }
            .width('100%')
          }
          if (this.formError !== '') {
            Text(this.formError)
              .fontSize(this.theme.scaled(13))
              .fontColor(this.theme.colors.error)
              .fontFamily(this.theme.fontFamily)
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .borderRadius(14)
              .backgroundColor(this.theme.colors.surfaceContainer)
          }
          Row({ space: 10 }) {
            Row() {
              ActionButton({
                label: Strings.t(K.cancel),
                variant: 'tonal',
                onTap: () => {
                  this.providerEditing = false;
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            Row() {
              ActionButton({
                label: Strings.t(K.save),
                variant: 'filled',
                onTap: () => {
                  this.submitProvider();
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  dialerFormView() {
    Column() {
      this.subHeader('Dialer · ' + this.dProxy, () => {
        this.dialerEditing = false;
      })
      Scroll() {
        Column({ space: 12 }) {
          Card({ inset: 14, cornerRadius: PROFILE_CARD_RADIUS }) {
            Column({ space: 14 }) {
              this.choiceRow(Strings.t(K.dialerProxy), this.dialerCandidates(), this.dDialerProxy,
                (v: string) => {
                  this.dDialerProxy = v;
                })
              this.textField(Strings.t(K.interfaceName), this.dInterface, '', false, (v: string) => {
                this.dInterface = v;
              })
              this.textField('routing-mark', this.dRoutingMark, '0', true, (v: string) => {
                this.dRoutingMark = v;
              })
              this.switchLine('mptcp', this.dMptcp, (v: boolean) => {
                this.dMptcp = v;
              })
            }
            .width('100%')
          }
          Row({ space: 10 }) {
            Row() {
              ActionButton({
                label: Strings.t(K.cancel),
                variant: 'tonal',
                onTap: () => {
                  this.dialerEditing = false;
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            Row() {
              ActionButton({
                label: Strings.t(K.save),
                variant: 'filled',
                onTap: () => {
                  this.submitDialer();
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }

  // ---- step bodies ----------------------------------------------------------

  @Builder
  proxiesStep() {
    Column({ space: 10 }) {
      Scroll() {
        Row({ space: 8 }) {
          this.stepAction(Strings.t(K.addCustomProxy), () => {
            this.startAddProxy();
          })
          this.stepAction('Import links', () => {
            this.linkOpen = true;
            this.formError = '';
          })
          this.stepAction('Validate', () => {
            this.validateProxies();
          })
          this.stepAction('Share links', () => {
            this.exportLinks();
          })
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')

      if (this.issueText !== '') {
        Text(this.issueText)
          .fontSize(this.theme.scaled(12))
          .fontFamily('monospace')
          .fontColor(this.theme.colors.onSurfaceVariant)
          .width('100%')
          .padding(12)
          .borderRadius(14)
          .backgroundColor(this.theme.colors.surfaceContainer)
      }
      if (this.shareText !== '') {
        Text(this.shareText)
          .fontSize(this.theme.scaled(11))
          .fontFamily('monospace')
          .fontColor(this.theme.colors.onSurface)
          .width('100%')
          .padding(12)
          .borderRadius(14)
          .backgroundColor(this.theme.colors.surfaceContainer)
          .copyOption(CopyOptions.LocalDevice)
      }
      if (this.draft.proxies.length === 0) {
        Text(Strings.t(K.nullTip, [Strings.t(K.proxies)]))
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ top: 28, bottom: 28 })
          .textAlign(TextAlign.Center)
          .borderRadius(PROFILE_CARD_RADIUS)
          .backgroundColor(this.theme.colors.surfaceContainer)
      }
      ForEach(this.draft.proxies, (p: CustomProxyDef, i: number) => {
        Card({ inset: 14, cornerRadius: PROFILE_CARD_RADIUS }) {
          Row({ space: 10 }) {
            Column({ space: 3 }) {
              Text(p.name())
                .fontSize(this.theme.scaled(16))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Text(p.type() + ' · ' + p.server() + ':' + p.port())
                .fontSize(this.theme.scaled(12))
                .fontFamily('monospace')
                .fontColor(this.theme.colors.onSurfaceVariant)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .onClick(() => {
              this.startEditProxy(i);
            })
            FormIconButton({
              symbol: $r('sys.symbol.trash'),
              label: Strings.t(K.delete),
              destructive: true,
              onTap: () => this.deleteProxy(i)
            })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }, (p: CustomProxyDef, i: number) => p.id + ':' + i.toString() + ':' + p.name() + ':' + p.server())
    }
    .width('100%')
  }

  @Builder
  stepAction(label: string, onTap: () => void) {
    Button(label)
      .fontSize(this.theme.scaled(13))
      .fontWeight(FontWeight.Medium)
      .fontColor(this.theme.colors.primary)
      .fontFamily(this.theme.fontFamily)
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .borderRadius(18)
      .backgroundColor(this.theme.colors.primaryContainer)
      .onClick(() => {
        onTap();
      })
  }

  @Builder
  groupsStep() {
    Column({ space: 10 }) {
      Row() {
        this.stepAction(Strings.t(K.addProxyGroup), () => {
          this.startAddGroup();
        })
      }
      .width('100%')
      if (this.draft.groups.length === 0) {
        Text(Strings.t(K.nullTip, [Strings.t(K.proxyGroup)]))
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ top: 28, bottom: 28 })
          .textAlign(TextAlign.Center)
          .borderRadius(PROFILE_CARD_RADIUS)
          .backgroundColor(this.theme.colors.surfaceContainer)
      }
      ForEach(this.draft.groups, (g: CustomGroupDef, i: number) => {
        Card({ inset: 14, cornerRadius: PROFILE_CARD_RADIUS }) {
          Row({ space: 10 }) {
            GroupIcon({ src: g.icon, groupName: g.name })
            Column({ space: 3 }) {
              Text(g.name)
                .fontSize(this.theme.scaled(16))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Text(g.type + ' · ' + g.members.length.toString() + ' members' +
                (g.use.length > 0 ? ' · use ' + g.use.join(', ') : ''))
                .fontSize(this.theme.scaled(12))
                .fontFamily('monospace')
                .fontColor(this.theme.colors.onSurfaceVariant)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .onClick(() => {
              this.startEditGroup(i);
            })
            FormIconButton({
              symbol: $r('sys.symbol.trash'),
              label: Strings.t(K.delete),
              destructive: true,
              onTap: () => this.deleteGroup(i)
            })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }, (g: CustomGroupDef, i: number) => g.name + ':' + i.toString() + ':' + g.type + ':' + g.icon)
    }
    .width('100%')
  }

  @Builder
  rulesStep() {
    Column({ space: 10 }) {
      Row() {
        this.stepAction(Strings.t(K.addRule), () => {
          this.startAddRule();
        })
      }
      .width('100%')
      if (this.draft.rules.length === 0) {
        Text(Strings.t(K.nullTip, [Strings.t(K.rules)]))
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ top: 28, bottom: 28 })
          .textAlign(TextAlign.Center)
          .borderRadius(PROFILE_CARD_RADIUS)
          .backgroundColor(this.theme.colors.surfaceContainer)
      }
      ForEach(this.draft.rules, (r: RuleDef, i: number) => {
        Card({ inset: 14, cornerRadius: PROFILE_CARD_RADIUS }) {
          Row({ space: 10 }) {
            Text(r.rawValue())
              .fontSize(this.theme.scaled(13))
              .fontFamily('monospace')
              .fontColor(this.theme.colors.onSurface)
              .layoutWeight(1)
              .onClick(() => {
                this.startEditRule(i);
              })
            FormIconButton({
              symbol: $r('sys.symbol.trash'),
              label: Strings.t(K.delete),
              destructive: true,
              onTap: () => this.deleteRule(i)
            })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }, (r: RuleDef, i: number) => r.id + ':' + i.toString() + ':' + r.rawValue())
    }
    .width('100%')
  }

  @Builder
  providerList(kind: string, list: CustomProviderDef[]) {
    Column({ space: 10 }) {
      Row() {
        this.stepAction(Strings.t(K.add) + ' · ' +
          (kind === 'rule' ? Strings.t(K.ruleProviders) : Strings.t(K.proxyProviders)), () => {
          this.startAddProvider(kind);
        })
      }
      .width('100%')
      if (list.length === 0) {
        Text(Strings.t(K.nullTip, [kind === 'rule' ? Strings.t(K.ruleProviders) : Strings.t(K.proxyProviders)]))
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ top: 20, bottom: 20 })
          .textAlign(TextAlign.Center)
          .borderRadius(PROFILE_CARD_RADIUS)
          .backgroundColor(this.theme.colors.surfaceContainer)
      }
      ForEach(list, (p: CustomProviderDef, i: number) => {
        Card({ inset: 14, cornerRadius: PROFILE_CARD_RADIUS }) {
          Row({ space: 10 }) {
            Column({ space: 3 }) {
              Text(p.name)
                .fontSize(this.theme.scaled(16))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Text(p.type + (p.type === 'inline' ? ' · ' + p.payload.length.toString() + ' entries' : ' · ' + p.url))
                .fontSize(this.theme.scaled(12))
                .fontFamily('monospace')
                .fontColor(this.theme.colors.onSurfaceVariant)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .onClick(() => {
              this.startEditProvider(kind, i);
            })
            FormIconButton({
              symbol: $r('sys.symbol.trash'),
              label: Strings.t(K.delete),
              destructive: true,
              onTap: () => this.deleteProvider(kind, i)
            })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        }
      }, (p: CustomProviderDef, i: number) => kind + ':' + p.name + ':' + i.toString() + ':' + p.type + ':' + p.url)
    }
    .width('100%')
  }

  @Builder
  dialersStep() {
    Column({ space: 10 }) {
      Text('Dialer options are written into each proxy definition (dialer-proxy, interface-name, routing-mark, mptcp).')
        .fontSize(this.theme.scaled(12))
        .fontColor(this.theme.colors.onSurfaceVariant)
        .fontFamily(this.theme.fontFamily)
        .width('100%')
        .padding({ left: 4, right: 4, top: 2, bottom: 2 })
      if (this.draft.proxies.length === 0) {
        Text(Strings.t(K.nullTip, [Strings.t(K.proxies)]))
          .fontSize(this.theme.scaled(14))
          .fontColor(this.theme.colors.onSurfaceVariant)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ top: 28, bottom: 28 })
          .textAlign(TextAlign.Center)
          .borderRadius(PROFILE_CARD_RADIUS)
          .backgroundColor(this.theme.colors.surfaceContainer)
      }
      ForEach(this.draft.proxies, (p: CustomProxyDef, i: number) => {
        Card({ inset: 14, cornerRadius: PROFILE_CARD_RADIUS }) {
          Row({ space: 10 }) {
            Column({ space: 3 }) {
              Text(p.name())
                .fontSize(this.theme.scaled(16))
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme.colors.onSurface)
                .fontFamily(this.theme.fontFamily)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Text(this.dialerSummary(p.name()))
                .fontSize(this.theme.scaled(12))
                .fontFamily('monospace')
                .fontColor(this.theme.colors.onSurfaceVariant)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Text(Strings.t(K.edit))
              .fontSize(this.theme.scaled(13))
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme.colors.primary)
              .fontFamily(this.theme.fontFamily)
              .padding(8)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.startEditDialer(p.name());
          })
        }
      }, (p: CustomProxyDef, i: number) => p.id + ':' + i.toString() + ':' + this.dialerSummary(p.name()))
    }
    .width('100%')
  }

  private dialerSummary(proxyName: string): string {
    const d: CustomDialerDef | null = this.dialerOf(proxyName);
    if (d === null) {
      return 'none';
    }
    const parts: string[] = [];
    if (d.dialerProxy !== '') {
      parts.push('dialer-proxy=' + d.dialerProxy);
    }
    if (d.interfaceName !== '') {
      parts.push('iface=' + d.interfaceName);
    }
    if (d.routingMark > 0) {
      parts.push('mark=' + d.routingMark.toString());
    }
    if (d.mptcp) {
      parts.push('mptcp');
    }
    return parts.length === 0 ? 'none' : parts.join(' ');
  }

  @Builder
  previewStep() {
    Column({ space: 12 }) {
      Card({ inset: 14, cornerRadius: PROFILE_CARD_RADIUS, fill: 'container' }) {
        Text(EditorApi.buildProfileYaml(this.draft) === '' ? Strings.t(K.noData) :
          EditorApi.buildProfileYaml(this.draft))
          .fontSize(12)
          .fontFamily('monospace')
          .fontColor(this.theme.colors.onSurface)
          .width('100%')
          .copyOption(CopyOptions.LocalDevice)
      }
      Row({ space: 10 }) {
        ActionButton({
          label: Strings.t(K.save),
          variant: 'filled',
          stretch: true,
          onTap: () => {
            this.saveProfile();
          }
        })
      }
      .width('100%')
      if (this.message !== '') {
        Text(this.message)
          .fontSize(this.theme.scaled(13))
          .fontColor(this.theme.colors.primary)
          .fontFamily(this.theme.fontFamily)
          .width('100%')
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .borderRadius(14)
          .backgroundColor(this.theme.colors.surfaceContainer)
      }
    }
    .width('100%')
  }

  build() {
    Column() {
      if (this.proxyEditing) {
        this.proxyFormView()
      } else if (this.linkOpen) {
        this.linkImportView()
      } else if (this.pickingIcon) {
        GroupIconPicker({
          groupName: this.gName,
          current: this.gIcon,
          onClose: () => {
            this.pickingIcon = false;
          },
          onPick: (value: string) => {
            this.gIcon = value;
            this.pickingIcon = false;
          }
        })
      } else if (this.groupEditing) {
        this.groupFormView()
      } else if (this.ruleEditing) {
        this.ruleFormView()
      } else if (this.providerEditing) {
        this.providerFormView()
      } else if (this.dialerEditing) {
        this.dialerFormView()
      } else {
        Column({ space: 10 }) {
          TextInput({ text: this.draft.name, placeholder: Strings.t(K.addProfile) })
            .height(48)
            .fontSize(this.theme.scaled(17))
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme.colors.onSurface)
            .placeholderColor(this.theme.colors.outline)
            .fontFamily(this.theme.fontFamily)
            .backgroundColor(this.theme.colors.surfaceContainer)
            .borderRadius(PROFILE_INPUT_RADIUS)
            .padding({ left: 14, right: 14 })
            .margin({ left: 16, right: 16, top: 8 })
            .onChange((v: string) => {
              const next: CustomProfileDraft = this.draftClone();
              next.name = v;
              this.draft = next;
              CustomProfileSession.setDraft(next.clone());
            })
          Scroll() {
            Row({ space: 8 }) {
              ForEach(STEP_KEYS, (key: string) => {
                this.stepChip(key, this.stepLabel(key))
              }, (key: string) => key)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
          .padding({ left: 16, right: 16 })

          Scroll() {
            Column() {
              if (this.step === 'proxies') {
                this.proxiesStep()
              } else if (this.step === 'groups') {
                this.groupsStep()
              } else if (this.step === 'rules') {
                this.rulesStep()
              } else if (this.step === 'providers') {
                Column({ space: 14 }) {
                  this.providerList('proxy', this.draft.proxyProviders)
                  Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5).opacity(0.6)
                    .margin({ left: 4, right: 4 })
                  this.providerList('rule', this.draft.ruleProviders)
                }
                .width('100%')
              } else if (this.step === 'dns') {
                this.dnsStep()
              } else if (this.step === 'dialers') {
                this.dialersStep()
              } else {
                this.previewStep()
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 6, bottom: 28 })
          }
          .layoutWeight(1)
          .width('100%')
          .align(Alignment.Top)
          .scrollBar(BarState.Off)

          Divider().color(this.theme.colors.outlineVariant).strokeWidth(0.5).opacity(0.6)

          Row({ space: 10 }) {
            Row() {
              ActionButton({
                label: 'New draft',
                variant: 'tonal',
                onTap: () => {
                  this.editingId = '';
                  this.draft = CustomProfileSession.ensureDraft(true);
                  this.message = '';
                  this.issueText = '';
                  this.shareText = '';
                  this.step = 'proxies';
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
            Row() {
              ActionButton({
                label: Strings.t(K.save),
                variant: 'filled',
                onTap: () => {
                  this.saveProfile();
                }
              })
            }
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 14 })
        }
        .width('100%')
        .height('100%')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme.colors.background)
  }
}
