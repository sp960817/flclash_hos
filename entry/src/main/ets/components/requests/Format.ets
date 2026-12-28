/**
 * Small display formatters shared by the WS5 Requests / Logs screens.
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { formatBytes, pad2 } from '../../services/Models';

/** Copies plain text to the system pasteboard (best effort; true on success). */
export function copyText(text: string): boolean {
  try {
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    pasteboard.getSystemPasteboard().setDataSync(data);
    return true;
  } catch (err) {
    return false;
  }
}

/** "12 ms" / "1.24 s" / "2m 05s" */
export function formatDuration(ms: number): string {
  if (!isFinite(ms) || ms <= 0) {
    return '0 ms';
  }
  if (ms < 1000) {
    return Math.round(ms).toString() + ' ms';
  }
  if (ms < 60000) {
    return (ms / 1000).toFixed(2) + ' s';
  }
  const totalSec = Math.floor(ms / 1000);
  const m = Math.floor(totalSec / 60);
  const s = totalSec % 60;
  return m.toString() + 'm ' + pad2(s) + 's';
}

/** "13:45:07" from a unix-ms timestamp (0 → "-"). */
export function clockHms(ms: number): string {
  if (!isFinite(ms) || ms <= 0) {
    return '-';
  }
  const d = new Date(ms);
  return pad2(d.getHours()) + ':' + pad2(d.getMinutes()) + ':' + pad2(d.getSeconds());
}

/** "13:45:07.123" from a unix-ms timestamp (log rows). */
export function clockHmsMs(ms: number): string {
  if (!isFinite(ms) || ms <= 0) {
    return '-';
  }
  const d = new Date(ms);
  return pad2(d.getHours()) + ':' + pad2(d.getMinutes()) + ':' + pad2(d.getSeconds()) + '.' +
    (d.getMilliseconds() < 100 ? (d.getMilliseconds() < 10 ? '00' : '0') : '') + d.getMilliseconds().toString();
}

/** RFC 3339 timestamp string (mitm `start`) → unix ms, or 0 when unparseable. */
export function rfc3339Millis(start: string): number {
  const t = Date.parse(start);
  return isFinite(t) ? t : 0;
}

/** "1.2 KB" for byte counts; "-" for zero when dashZero. */
export function bytesText(bytes: number, dashZero: boolean = false): string {
  if (dashZero && bytes <= 0) {
    return '-';
  }
  return formatBytes(bytes);
}

/** Joins a chain list "A → B → C". */
export function chainsText(chains: string[]): string {
  if (chains.length === 0) {
    return '-';
  }
  return chains.join(' → ');
}

/** "used / limit (NN%)" for CoreStats budgets. */
export function budgetText(used: number, limit: number): string {
  let pct = 0;
  if (limit > 0) {
    pct = Math.round((used / limit) * 1000) / 10;
  }
  return formatBytes(used) + ' / ' + formatBytes(limit) + ' (' + pct.toString() + '%)';
}

/** "ip:port" when a port is present. */
export function hostPort(host: string, port: number): string {
  if (port <= 0) {
    return host;
  }
  return host + ':' + port.toString();
}

/** Shortens a long text for a single-line cell. */
export function clamp(s: string, max: number): string {
  if (s.length <= max) {
    return s;
  }
  return s.substring(0, max - 1) + '…';
}
