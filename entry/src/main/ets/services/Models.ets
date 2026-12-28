/**
 * Typed models mirroring the JSON-RPC 2.0 DTOs of FlClash v0.9.7
 * (lib/core/api/dto.dart in concord-net/FlClash).
 */

export type CoreState = 'disconnected' | 'connecting' | 'connected' | 'error';

export interface ProfileItem {
  id: string;
  name: string;
  /** 'url' | 'file' | 'inline' */
  type: string;
  path: string;
  url?: string;
  selected: boolean;
  updatedAt: number;
}

export interface ProxyNode {
  name: string;
  type: string;
  delay?: number;
  alive?: boolean;
  selected?: boolean;
}

export interface ProxyGroup {
  name: string;
  type: string;
  now?: string;
  nodes: ProxyNode[];
}

export interface RuleItem {
  index: number;
  type: string;
  payload: string;
  proxy: string;
}

export interface ConnectionItem {
  id: string;
  host: string;
  destinationIP?: string;
  destinationPort: string;
  network: string;
  type: string;
  rule: string;
  rulePayload: string;
  proxyName?: string;
  chains?: string[];
  upload: number;
  download: number;
  start: string;
}

export interface LogItem {
  time: number;
  /** 'debug' | 'info' | 'warning' | 'error' */
  level: string;
  message: string;
}

export interface TrafficSample {
  up: number;
  down: number;
  ts: number;
}

export interface EngineState {
  running: boolean;
  mode?: string;
}

export interface CoreStats {
  uptimeMs?: number;
  memoryBytes?: number;
  connections?: number;
}

export interface GeneralState {
  tun?: boolean;
  dns?: string;
  port?: number;
  mode?: string;
  raw?: string;
}

/** App-level settings kept on device (Settings page). */
export interface AppSettings {
  tunEnabled: boolean;
  dnsServer: string;
  mixedPort: number;
  themeMode: string;
  language: string;
  mtu: number;
  ipv4Address: string;
  ipv6Enabled: boolean;
}

export class RpcError extends Error {
  code: string;

  constructor(code: string, message: string) {
    super(message);
    this.name = 'RpcError';
    this.code = code;
  }
}

export function parseTraffic(obj: Record<string, Object>): TrafficSample {
  let upRaw = obj['up'];
  if (upRaw === undefined) {
    upRaw = obj['upload'];
  }
  let downRaw = obj['down'];
  if (downRaw === undefined) {
    downRaw = obj['download'];
  }
  let tsRaw = obj['ts'];
  if (tsRaw === undefined) {
    tsRaw = Date.now();
  }
  const up = Number(upRaw === undefined ? 0 : upRaw);
  const down = Number(downRaw === undefined ? 0 : downRaw);
  const ts = Number(tsRaw);
  return { up: isFinite(up) ? up : 0, down: isFinite(down) ? down : 0, ts: ts };
}

export function formatBytes(bytes: number): string {
  if (!isFinite(bytes) || bytes <= 0) {
    return '0 B';
  }
  const units: string[] = ['B', 'KB', 'MB', 'GB', 'TB'];
  let value = bytes;
  let idx = 0;
  while (value >= 1024 && idx < units.length - 1) {
    value = value / 1024;
    idx++;
  }
  return (idx === 0 ? value.toFixed(0) : value.toFixed(2)) + ' ' + units[idx];
}

export function formatSpeed(bytesPerSec: number): string {
  return formatBytes(bytesPerSec) + '/s';
}

export function pad2(n: number): string {
  return n < 10 ? '0' + n.toString() : n.toString();
}

export function formatTime(ts: number): string {
  const d = new Date(ts);
  return pad2(d.getHours()) + ':' + pad2(d.getMinutes()) + ':' + pad2(d.getSeconds());
}
