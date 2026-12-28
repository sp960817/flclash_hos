/**
 * App-level model facade.
 *
 * The protocol DTOs and their pure parsers live in ./models/CoreModels
 * (WS0 — mirror of concord 75f4014 schema/api.json); this file re-exports
 * them for existing imports (`from '../services/Models'`) and keeps the
 * small formatting helpers + device-local settings shape.
 */
import { Traffic } from './models/CoreModels';

export {
  ConnectionCounter,
  ConnectionDelta,
  ConnectionEnd,
  ConnectionFailure,
  ConnectionInfo,
  ConnectionItem,
  ConnectionSnapshot,
  ConnectionStats,
  ConnectionTiming,
  CoreEvent,
  CoreState,
  CoreStats,
  CreditLedger,
  DelayRecord,
  DelayResult,
  DelayRunEvent,
  DnsEntry,
  DnsStats,
  EngineStatus,
  GeneralState,
  GeoStats,
  GroupInfo,
  LogEntry,
  LogItem,
  MeshLogin,
  MeshStatus,
  MitmStats,
  NodeInfo,
  ProcessStats,
  ProxyDelta,
  ProxyGroup,
  ProxyGroups,
  ProxyNode,
  ProxyState,
  RouteStamp,
  RuleEntry,
  RuleItem,
  RuleStats,
  RpcError,
  RuntimeStats,
  ScriptStats,
  ServiceFault,
  TailscaleStats,
  Traffic,
  TunState,
  TunStats,
  WarningInfo,
  WatchEventBatch,
  WatchOpen
} from './models/CoreModels';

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

/** Legacy traffic row read by components/DashboardView.ets (up/down + ts). */
export interface TrafficSample {
  up: number;
  down: number;
  totalUp: number;
  totalDown: number;
  ts: number;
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

export function trafficSampleOf(traffic: Traffic, ts: number): TrafficSample {
  return {
    up: traffic.up,
    down: traffic.down,
    totalUp: traffic.totalUp,
    totalDown: traffic.totalDown,
    ts: ts
  };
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

