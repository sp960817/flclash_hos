/**
 * Single-core session hand-over file (WS0).
 *
 * The VPN extension process owns the one Concord core whenever the VPN is on.
 * After `concord_listen` succeeds it writes `filesDir/concord-session.json`:
 *
 *     {"publication": "...", "socket": "...", "token": "...", "startedAt": 0, "startedUptimeMs": 0}
 *
 * `startedAt` (wall-clock ms) and `startedUptimeMs` (monotonic ms since boot,
 * including deep sleep) stay 0 until the extension has actually started the
 * tunnel (`markRunning`). Each publication has a UUID-scoped atomic running
 * stamp read by inspect(); a late stamp never replaces the session file.
 * The UI derives the running duration from the
 * monotonic pair so lock screen, UI restart and wall-clock changes cannot
 * shrink or reset it; a new session file (new token) starts a new duration.
 *
 * The UI process reads that file and dials the extension's listener with
 * `ConcordCore.connectExternal(socket, token)` instead of starting a second
 * core over the same home directory. The extension removes the file on
 * teardown (`CoreSession.clear`).
 *
 * Confidentiality: `filesDir` is the app's private sandbox directory (not
 * readable by other apps). SDK 26 `@ohos.file.fs` has no chmodSync and
 * `@ohos.fileio` is deprecated since API 9, so the file is written atomically
 * (temp file + renameSync) with the sandbox's default mode instead of an
 * explicit 0600. The socket itself is created by concord with mode 0600
 * (`crates/ffi/src/listen.rs`).
 */
import { util } from '@kit.ArkTS';
import { fileIo as fs } from '@kit.CoreFileKit';
import { systemDateTime } from '@kit.BasicServicesKit';

export const SESSION_FILE_NAME: string = 'concord-session.json';
export const SOCKET_FILE_NAME: string = 'concord.sock';

/** Which process the AppStore runs in: the UI ability or the VPN extension ability. */
export type CoreRole = 'ui' | 'extension';

interface RunningStamp {
  startedAt: number;
  startedUptimeMs: number;
}

export interface CoreSessionInfo {
  publication?: string;
  diagnosticId?: number;
  socket: string;
  token: string;
  /** Wall-clock ms when the tunnel became running; 0 when not marked yet. */
  startedAt: number;
  /** Monotonic ms since boot (including deep sleep); 0 when unavailable. */
  startedUptimeMs: number;
}

/** Result of inspecting the hand-over file: distinguishes absence from read errors. */
export interface CoreSessionReadResult {
  status: 'ok' | 'missing' | 'error';
  info: CoreSessionInfo | null;
  error: string;
}

function safeNumber(value: Object | undefined): number {
  if (typeof value === 'number') {
    const n: number = value as number;
    if (isFinite(n) && n > 0) {
      return Math.floor(n);
    }
  }
  return 0;
}

/** Monotonic milliseconds since boot (includes deep sleep); 0 when unavailable. */
export function sessionUptimeMs(): number {
  try {
    const ms: number = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false);
    return typeof ms === 'number' && isFinite(ms) && ms > 0 ? Math.floor(ms) : 0;
  } catch (err) {
    return 0;
  }
}

export class CoreSession {
  // Independent correlation number, never derived from the socket or token.
  static diagnosticId: number = 0;

  /** Unix socket path the extension's listener uses. */
  static socketPath(filesDir: string): string {
    return filesDir + '/' + SOCKET_FILE_NAME;
  }

  /** Hand-over file path. */
  static path(filesDir: string): string {
    return filesDir + '/' + SESSION_FILE_NAME;
  }

  /** Writes the session file atomically. Returns false when the write failed. */
  static write(filesDir: string, socketPath: string, token: string,
    startedAt: number = 0, startedUptimeMs: number = 0): boolean {
    if (filesDir === '' || socketPath === '' || token === '') {
      return false;
    }
    const target = CoreSession.path(filesDir);
    let publication = '';
    try {
      publication = util.generateRandomUUID(false);
    } catch {
      return false;
    }
    const info: CoreSessionInfo = {
      publication: publication,
      diagnosticId: CoreSession.diagnosticId,
      socket: socketPath,
      token: token,
      startedAt: safeNumber(startedAt),
      startedUptimeMs: safeNumber(startedUptimeMs)
    };
    const lock = CoreSession.acquire(filesDir);
    if (!lock) {
      return false;
    }
    try {
      const previous = CoreSession.read(filesDir);
      if (!CoreSession.publish(target, JSON.stringify(info), publication)) {
        return false;
      }
      CoreSession.removeStamp(filesDir, previous);
      return true;
    } finally {
      CoreSession.release(lock);
    }
  }

  private static stampPath(filesDir: string, publication: string): string {
    return filesDir + '/' + publication + '.concord-running';
  }

  private static removeStamp(filesDir: string, info: CoreSessionInfo | null): void {
    if (info && info.publication) {
      try {
        fs.unlinkSync(CoreSession.stampPath(filesDir, info.publication));
      } catch {
        // An unstarted publication has no stamp.
      }
    }
  }

  private static publish(target: string, text: string, publication: string): boolean {
    const tmp = target + '.' + publication + '.tmp';
    try {
      const file = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      try {
        fs.writeSync(file.fd, text);
      } finally {
        fs.closeSync(file);
      }
      fs.renameSync(tmp, target);
      return true;
    } catch (err) {
      try {
        if (fs.accessSync(tmp)) {
          fs.unlinkSync(tmp);
        }
      } catch (cleanupErr) {
        // best effort
      }
      return false;
    }
  }

  /**
   * Distinguishes an absent session file ('missing') from a present but
   * unreadable or malformed one ('error'). Callers that retire live state on
   * absence must not treat a transient read error as a torn-down VPN.
   */
  static inspect(filesDir: string): CoreSessionReadResult {
    if (filesDir === '') {
      return { status: 'missing', info: null, error: '' };
    }
    const target = CoreSession.path(filesDir);
    let exists = false;
    try {
      exists = fs.accessSync(target);
    } catch (err) {
      return { status: 'error', info: null, error: 'access failed' };
    }
    if (!exists) {
      return { status: 'missing', info: null, error: '' };
    }
    let text = '';
    try {
      text = fs.readTextSync(target);
    } catch (err) {
      return { status: 'error', info: null, error: 'read failed' };
    }
    if (text === '') {
      return { status: 'error', info: null, error: 'empty session file' };
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      if (parsed === null || parsed === undefined || typeof parsed !== 'object' || Array.isArray(parsed)) {
        return { status: 'error', info: null, error: 'invalid session payload' };
      }
      const socketRaw = parsed['socket'];
      const tokenRaw = parsed['token'];
      if (typeof socketRaw !== 'string' || typeof tokenRaw !== 'string') {
        return { status: 'error', info: null, error: 'invalid session field types' };
      }
      const socketPath = socketRaw as string;
      const token = tokenRaw as string;
      if (socketPath === '' || token === '') {
        return { status: 'error', info: null, error: 'empty session fields' };
      }
      const raw = parsed['publication'];
      const publication = typeof raw === 'string' && /^[a-f0-9-]{36}$/i.test(raw as string) ? raw as string : '';
      let stamp = parsed;
      if (publication !== '') {
        const path = CoreSession.stampPath(filesDir, publication);
        if (fs.accessSync(path)) {
          stamp = JSON.parse(fs.readTextSync(path)) as Record<string, Object>;
        }
      }
      return {
        status: 'ok',
        info: {
          publication: publication,
          diagnosticId: safeNumber(parsed['diagnosticId']),
          socket: socketPath,
          token: token,
          startedAt: safeNumber(stamp['startedAt']),
          startedUptimeMs: safeNumber(stamp['startedUptimeMs'])
        },
        error: ''
      };
    } catch (err) {
      return { status: 'error', info: null, error: 'malformed session file' };
    }
  }

  /** Reads the hand-over file; null when absent or malformed. */
  static read(filesDir: string): CoreSessionInfo | null {
    const result = CoreSession.inspect(filesDir);
    return result.status === 'ok' ? result.info : null;
  }

  /**
   * Marks the published session as running (first successful tunnel start).
   * Idempotent: a later call never resets an already recorded start. Returns
   * false when no session file exists (e.g. teardown already cleared it).
   */
  static markRunning(filesDir: string, expectedId: number = 0, expectedToken: string = ''): boolean {
    const info = CoreSession.read(filesDir);
    if (info === null || (expectedId > 0 && info.diagnosticId !== expectedId) ||
      (expectedToken !== '' && (info.token !== expectedToken || info.socket !== CoreSession.socketPath(filesDir)))) {
      return false;
    }
    if (info.startedAt > 0 || info.startedUptimeMs > 0) {
      return true;
    }
    const wall: number = Date.now();
    const uptime: number = sessionUptimeMs();
    if (!(wall > 0) && !(uptime > 0)) {
      return false;
    }
    const publication = info.publication;
    if (!publication) {
      // Legacy files remain readable but have no isolated write destination.
      return false;
    }
    const stamp: RunningStamp = { startedAt: safeNumber(wall), startedUptimeMs: safeNumber(uptime) };
    if (!CoreSession.publish(CoreSession.stampPath(filesDir, publication), JSON.stringify(stamp), publication)) {
      return false;
    }
    const current = CoreSession.inspect(filesDir);
    if (current.status === 'error') {
      return false;
    }
    if (!current.info || current.info.publication !== publication) {
      CoreSession.removeStamp(filesDir, info);
      return false;
    }
    return true;
  }

  // A stable inode is essential: the hand-over itself is replaced by rename.
  // Never unlink this lock file. Contention or I/O failure vetoes the action.
  private static acquire(filesDir: string): fs.File | null {
    if (!filesDir) {
      return null;
    }
    let lock: fs.File | undefined;
    try {
      lock = fs.openSync(CoreSession.path(filesDir) + '.lock', fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
      lock.tryLock(true);
      return lock;
    } catch {
      if (lock) {
        try {
          fs.closeSync(lock);
        } catch {
          // No lock acquired.
        }
      }
      return null;
    }
  }

  private static release(lock: fs.File): void {
    try {
      lock.unlock();
    } catch {
      // Still close the descriptor if explicit unlock fails.
    }
    try {
      fs.closeSync(lock);
    } catch {
      // Never interrupt connection teardown after an attempted release.
    }
  }

  /** Revalidate the retiring owner under the same lock used by write(). */
  static clear(filesDir: string, expectedToken: string, ownsSocket?: () => boolean): boolean {
    const lock = CoreSession.acquire(filesDir);
    if (!lock) {
      return false;
    }
    try {
      const current = CoreSession.read(filesDir);
      if (!current || current.token !== expectedToken || current.socket !== CoreSession.socketPath(filesDir)) {
        return false;
      }
      fs.unlinkSync(CoreSession.path(filesDir));
      CoreSession.removeStamp(filesDir, current);
      if (ownsSocket && ownsSocket()) {
        fs.unlinkSync(CoreSession.socketPath(filesDir));
      }
      return true;
    } catch {
      return false;
    } finally {
      CoreSession.release(lock);
    }
  }

  /** Exclude a replacement publication while an ability-wide stop is in flight. */
  static async stopIfVacant(filesDir: string, stop: () => Promise<void>): Promise<void> {
    const lock = CoreSession.acquire(filesDir);
    if (!lock) {
      return;
    }
    try {
      if (CoreSession.inspect(filesDir).status === 'missing' && !fs.accessSync(CoreSession.socketPath(filesDir))) {
        await stop();
      }
    } catch {
      // Uncertain listener state vetoes dispatch. Never retry a global stop.
    } finally {
      CoreSession.release(lock);
    }
  }

  /** Stable identity of a session entry, used to avoid reconnect loops. */
  static key(info: CoreSessionInfo | null): string {
    if (info === null) {
      return '';
    }
    return info.socket + '|' + info.token;
  }
}
