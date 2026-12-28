/**
 * Mesh (Tailscale) models — WS8 port of FlClash v0.9.7
 * `lib/core/api/mesh_dto.dart` (MeshPeer, MeshPingResult, MeshStatus.nameOf)
 * and `lib/models/config.dart` Tailscale / TailscaleInbound.
 *
 * Wire shapes follow concord pin schema/api.json:
 *   MeshStatus   {network, state, login{state,url?,error?}, error?, name, own?, exitNode, peers[MeshPeer]}
 *   MeshPeer     {id, name, dnsName, addrs[], os, online, exitOption, lastSeen, keyExpiry, routes[], rx, tx}
 *   MeshPingResult {latencyUs, path:'direct'|'relay'|'peer', via}
 *
 * Tailscale settings are device-local prefs (FlClash keeps them in its Config
 * JSON); they persist through SettingsStore under flat `tailscale.*` keys.
 */
import { ProxyGroups } from './CoreModels';
import { SettingsStore } from '../SettingsStore';

export type MeshPath = 'direct' | 'relay' | 'peer';

export interface MeshPeerInfo {
  id: string;
  name: string;
  dnsName: string;
  addrs: string[];
  os: string;
  online: boolean;
  exitOption: boolean;
  /** Unix ms; 0 when unknown. */
  lastSeen: number;
  /** Unix ms; 0 when the key does not expire. */
  keyExpiry: number;
  routes: string[];
  rx: number;
  tx: number;
}

function asRecord(value: Object | null | undefined): Record<string, Object> | null {
  if (value === null || value === undefined) {
    return null;
  }
  if (typeof value !== 'object') {
    return null;
  }
  if (Array.isArray(value)) {
    return null;
  }
  return value as Record<string, Object>;
}

function recStr(rec: Record<string, Object>, key: string, def: string): string {
  const v: Object | undefined = rec[key];
  if (v !== undefined && typeof v === 'string') {
    return v as string;
  }
  return def;
}

function recNum(rec: Record<string, Object>, key: string, def: number): number {
  const v: Object | undefined = rec[key];
  if (v !== undefined && typeof v === 'number') {
    return v as number;
  }
  return def;
}

function recBool(rec: Record<string, Object>, key: string, def: boolean): boolean {
  const v: Object | undefined = rec[key];
  if (v !== undefined && typeof v === 'boolean') {
    return v as boolean;
  }
  return def;
}

function recStrArray(rec: Record<string, Object>, key: string): string[] {
  const out: string[] = [];
  const v: Object | undefined = rec[key];
  if (v !== undefined && Array.isArray(v)) {
    const arr: Object[] = v as Object[];
    for (let i = 0; i < arr.length; i++) {
      if (typeof arr[i] === 'string') {
        out.push(arr[i] as string);
      }
    }
  }
  return out;
}

export function parseMeshPeer(value: Object | null): MeshPeerInfo | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  return {
    id: recStr(rec, 'id', ''),
    name: recStr(rec, 'name', ''),
    dnsName: recStr(rec, 'dnsName', ''),
    addrs: recStrArray(rec, 'addrs'),
    os: recStr(rec, 'os', ''),
    online: recBool(rec, 'online', false),
    exitOption: recBool(rec, 'exitOption', false),
    lastSeen: recNum(rec, 'lastSeen', 0),
    keyExpiry: recNum(rec, 'keyExpiry', 0),
    routes: recStrArray(rec, 'routes'),
    rx: recNum(rec, 'rx', 0),
    tx: recNum(rec, 'tx', 0)
  };
}

export interface MeshPingResult {
  latencyUs: number;
  path: MeshPath;
  via: string;
}

export function parseMeshPingResult(value: Object | null): MeshPingResult | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  const rawPath: string = recStr(rec, 'path', 'relay');
  let path: MeshPath = 'relay';
  if (rawPath === 'direct' || rawPath === 'relay' || rawPath === 'peer') {
    path = rawPath;
  }
  return {
    latencyUs: recNum(rec, 'latencyUs', 0),
    path: path,
    via: recStr(rec, 'via', '')
  };
}

/** Parses the `own` field of a MeshStatus (null when absent). */
export function parseOwnPeer(value: Object | null | undefined): MeshPeerInfo | null {
  if (value === null || value === undefined) {
    return null;
  }
  return parseMeshPeer(value);
}

/** Parses the `peers` array of a MeshStatus. */
export function parsePeerList(value: Object | null | undefined): MeshPeerInfo[] {
  const out: MeshPeerInfo[] = [];
  if (value === null || value === undefined || !Array.isArray(value)) {
    return out;
  }
  const arr: Object[] = value as Object[];
  for (let i = 0; i < arr.length; i++) {
    const peer = parseMeshPeer(arr[i]);
    if (peer !== null) {
      out.push(peer);
    }
  }
  return out;
}

function trimDot(name: string): string {
  return name.length > 0 && name.endsWith('.') ? name.substring(0, name.length - 1) : name;
}

/**
 * `MeshStatus.nameOf` (FlClash v0.9.7 mesh_dto.dart): the `ComputedName` of
 * Tailscale's `tailcfg.Node.InitDisplayNames` — a device shared in from
 * another tailnet keeps its full name.
 */
export function meshPeerName(own: MeshPeerInfo | null, peer: MeshPeerInfo): string {
  const dns: string = trimDot(peer.dnsName);
  if (dns === '') {
    return peer.name;
  }
  const local: string = trimDot(own !== null ? own.dnsName : '');
  if (local === '') {
    return dns;
  }
  const dot: number = local.indexOf('.');
  const suffix: string = '.' + (dot < 0 ? local : local.substring(dot + 1));
  if (dns.length > suffix.length && dns.endsWith(suffix)) {
    return dns.substring(0, dns.length - suffix.length);
  }
  return dns;
}

export function meshOnlineCount(peers: MeshPeerInfo[]): number {
  let n = 0;
  for (let i = 0; i < peers.length; i++) {
    if (peers[i].online) {
      n++;
    }
  }
  return n;
}

/** Peers sorted like FlClash TailnetDevices: by display name (lowercase), then id. */
export function sortPeers(own: MeshPeerInfo | null, peers: MeshPeerInfo[]): MeshPeerInfo[] {
  const copy: MeshPeerInfo[] = peers.slice();
  copy.sort((a: MeshPeerInfo, b: MeshPeerInfo) => {
    const na: string = meshPeerName(own, a).toLowerCase();
    const nb: string = meshPeerName(own, b).toLowerCase();
    if (na < nb) {
      return -1;
    }
    if (na > nb) {
      return 1;
    }
    return a.id < b.id ? -1 : (a.id > b.id ? 1 : 0);
  });
  return copy;
}

/**
 * Built-in direct outbound. FlClash leaves `dialer-proxy` out for "Direct"; on
 * HarmonyOS an empty value makes tsnet dial control/DERP on Go-created sockets,
 * which the VPN's per-fd protect cannot keep out of the TUN (the control fetch
 * then times out). Naming DIRECT keeps the same direct route while Concord
 * carries those TCP streams through its own protected socket factory.
 */
export const DIRECT_DIALER: string = 'DIRECT';

/**
 * Tailscale settings (FlClash `Tailscale` in lib/models/config.dart):
 *   enable, hostname, authKey, controlUrl, ephemeral, acceptRoutes,
 *   exitNode, exitNodeAllowLanAccess, inbound{tcp[], udp[]}
 */
export class TailscaleSettings {
  enable: boolean = false;
  hostname: string = '';
  authKey: string = '';
  controlUrl: string = '';
  ephemeral: boolean = false;
  acceptRoutes: boolean = false;
  /** Saved exit node address (peer addr or name), '' for none. */
  exitNode: string = '';
  exitNodeAllowLanAccess: boolean = false;
  inboundTcp: number[] = [];
  inboundUdp: number[] = [];

  copy(): TailscaleSettings {
    const s: TailscaleSettings = new TailscaleSettings();
    s.enable = this.enable;
    s.hostname = this.hostname;
    s.authKey = this.authKey;
    s.controlUrl = this.controlUrl;
    s.ephemeral = this.ephemeral;
    s.acceptRoutes = this.acceptRoutes;
    s.exitNode = this.exitNode;
    s.exitNodeAllowLanAccess = this.exitNodeAllowLanAccess;
    s.inboundTcp = this.inboundTcp.slice();
    s.inboundUdp = this.inboundUdp.slice();
    return s;
  }

  sameInbound(other: TailscaleSettings): boolean {
    return this.inboundTcp.join(',') === other.inboundTcp.join(',') &&
      this.inboundUdp.join(',') === other.inboundUdp.join(',');
  }

  static dialer(profileId: string): string {
    return profileId === '' ? '' : SettingsStore.get().getString('tailscale.dialer.' + profileId, '');
  }

  static saveDialer(profileId: string, name: string): void {
    if (profileId !== '') {
      SettingsStore.get().setString('tailscale.dialer.' + profileId, name);
    }
  }

  /** `Tailscale.coreJson()` of FlClash — the `mesh.tailscale` section of a profile.
   * "Direct" names the built-in DIRECT outbound (see DIRECT_DIALER above): the
   * control/DERP sockets stay direct but go through Concord's protected dialer. */
  toCoreParams(profileId: string = ''): Record<string, Object> {
    const out: Record<string, Object> = {};
    const dialer = TailscaleSettings.dialer(profileId);
    out['dialer-proxy'] = dialer !== '' ? dialer : DIRECT_DIALER;
    out['enable'] = true;
    out['accept-routes'] = this.acceptRoutes;
    out['ephemeral'] = this.ephemeral;
    out['exit-node-allow-lan-access'] = this.exitNodeAllowLanAccess;
    if (this.hostname !== '') {
      out['hostname'] = this.hostname;
    }
    if (this.authKey !== '') {
      out['auth-key'] = this.authKey;
    }
    if (this.controlUrl !== '') {
      out['control-url'] = this.controlUrl;
    }
    if (this.exitNode !== '') {
      out['exit-node'] = this.exitNode;
    }
    return out;
  }

  /**
   * `tailscaleInbound` of config.apply (schema TailscaleInbound {tcp:int[], udp:int[]}):
   * whole — absent opens none.
   */
  toInboundParams(): Record<string, Object> {
    const out: Record<string, Object> = {};
    out['tcp'] = this.inboundTcp.slice();
    out['udp'] = this.inboundUdp.slice();
    return out;
  }

  static load(): TailscaleSettings {
    const store: SettingsStore = SettingsStore.get();
    const s: TailscaleSettings = new TailscaleSettings();
    s.enable = store.getBoolean('tailscale.enable', false);
    s.hostname = store.getString('tailscale.hostname', '');
    s.authKey = store.getString('tailscale.authKey', '');
    s.controlUrl = store.getString('tailscale.controlUrl', '');
    s.ephemeral = store.getBoolean('tailscale.ephemeral', false);
    s.acceptRoutes = store.getBoolean('tailscale.acceptRoutes', false);
    s.exitNode = store.getString('tailscale.exitNode', '');
    s.exitNodeAllowLanAccess = store.getBoolean('tailscale.exitNodeAllowLanAccess', false);
    s.inboundTcp = parseStoredPorts(store.getString('tailscale.inboundTcp', '[]'));
    s.inboundUdp = parseStoredPorts(store.getString('tailscale.inboundUdp', '[]'));
    return s;
  }

  save(): void {
    const store: SettingsStore = SettingsStore.get();
    if (!store.isReady()) {
      return;
    }
    store.setBoolean('tailscale.enable', this.enable);
    store.setString('tailscale.hostname', this.hostname);
    store.setString('tailscale.authKey', this.authKey);
    store.setString('tailscale.controlUrl', this.controlUrl);
    store.setBoolean('tailscale.ephemeral', this.ephemeral);
    store.setBoolean('tailscale.acceptRoutes', this.acceptRoutes);
    store.setString('tailscale.exitNode', this.exitNode);
    store.setBoolean('tailscale.exitNodeAllowLanAccess', this.exitNodeAllowLanAccess);
    store.setString('tailscale.inboundTcp', JSON.stringify(this.inboundTcp));
    store.setString('tailscale.inboundUdp', JSON.stringify(this.inboundUdp));
  }
}

function parseStoredPorts(text: string): number[] {
  const out: number[] = [];
  if (text === '') {
    return out;
  }
  try {
    const parsed = JSON.parse(text) as Object;
    if (Array.isArray(parsed)) {
      const arr: Object[] = parsed as Object[];
      for (let i = 0; i < arr.length; i++) {
        if (typeof arr[i] === 'number') {
          const p: number = arr[i] as number;
          if (p >= 1 && p <= 65535 && out.indexOf(p) < 0) {
            out.push(p);
          }
        }
      }
    }
  } catch (err) {
    // corrupt pref: treat as no ports
  }
  return out;
}

/**
 * Parses an inbound port list the way FlClash `_parsePorts` does:
 * separators spaces / commas / full-width commas / ideographic commas;
 * returns null when any token is not a port from 1 to 65535.
 */
export function parsePortList(text: string): number[] | null {
  const out: number[] = [];
  const normalized: string = text.replace(/[，、\s]+/g, ' ').trim();
  if (normalized === '') {
    return out;
  }
  const tokens: string[] = normalized.split(' ');
  for (let i = 0; i < tokens.length; i++) {
    const tok: string = tokens[i];
    if (tok === '') {
      continue;
    }
    if (!/^\d+$/.test(tok)) {
      return null;
    }
    const port: number = Number.parseInt(tok, 10);
    if (Number.isNaN(port) || port < 1 || port > 65535) {
      return null;
    }
    if (out.indexOf(port) < 0) {
      out.push(port);
    }
  }
  return out;
}

export function formatPortList(ports: number[]): string {
  return ports.join(', ');
}

/** FlClash validateControlUrl: the core refuses the whole config for any other scheme. */
export function isValidControlUrl(value: string): boolean {
  const v: string = value.trim();
  if (v === '') {
    return true;
  }
  return /^https?:\/\/[^\s/]+/i.test(v);
}

/**
 * FlClash validateHost (`_isHost`): an IPv6 literal (contains ':') or a host
 * name of at most 253 chars whose dot-separated labels match
 * `^[A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?$`. Empty is allowed.
 */
export function isValidHostname(value: string): boolean {
  const v: string = value.trim();
  if (v === '') {
    return true;
  }
  if (v.indexOf(':') >= 0) {
    return /^[0-9A-Fa-f:.%]+$/.test(v);
  }
  if (v.length > 253) {
    return false;
  }
  const labels: string[] = v.split('.');
  for (let i = 0; i < labels.length; i++) {
    if (!/^[A-Za-z0-9_]([A-Za-z0-9_-]{0,61}[A-Za-z0-9_])?$/.test(labels[i])) {
      return false;
    }
  }
  return true;
}

/** `_dnsLabel` of FlClash (Tailscale's util/dnsname SanitizeLabel). */
export function sanitizeHostname(raw: string): string {
  let s: string = raw.substring(0, 63);
  s = s.replace(/^[^a-zA-Z0-9]+|[^a-zA-Z0-9]+$/g, '');
  s = s.replace(/[ .@_]/g, '-');
  s = s.replace(/[^a-zA-Z0-9-]/g, '');
  return s.toLowerCase();
}

/** Formats a unix-ms timestamp as `YYYY-MM-DD HH:mm` (local time), '' for 0. */
export function formatMeshTime(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const d: Date = new Date(ms);
  const pad = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
  return d.getFullYear().toString() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + ' ' +
    pad(d.getHours()) + ':' + pad(d.getMinutes());
}


// Only actual outbound names are valid dialers. Exclude synthetic targets,
// especially TAILSCALE itself, which would route the control plane into a loop.
export function dialerTargets(state: ProxyGroups, groups: boolean): string[] {
  const names: Set<string> = new Set<string>();
  const reserved: string[] = ['DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'PASS-RULE', 'COMPATIBLE',
    'TAILSCALE', 'GLOBAL', 'REJECT-NO-DROP', 'REJECT-TINYGIF', 'REJECT-IMG', 'REJECT-DICT',
    'REJECT-ARRAY', 'REJECT-200', 'REJECT-VIDEO'];
  const add = (name: string): void => {
    if (name.trim() !== '' && !reserved.includes(name)) {
      names.add(name);
    }
  };
  if (groups) {
    for (const group of state.groups) {
      add(group.name);
    }
  } else {
    for (const node of state.nodes) {
      add(node.name);
    }
  }
  return Array.from(names);
}
