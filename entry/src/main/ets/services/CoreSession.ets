/**
 * Single-core session hand-over file (WS0).
 *
 * The VPN extension process owns the one Concord core whenever the VPN is on.
 * After `concord_listen` succeeds it writes `filesDir/concord-session.json`:
 *
 *     {"socket": "<filesDir>/concord.sock", "token": "<32 lowercase hex>"}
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
import { fileIo as fs } from '@kit.CoreFileKit';

export const SESSION_FILE_NAME: string = 'concord-session.json';
export const SOCKET_FILE_NAME: string = 'concord.sock';

/** Which process the AppStore runs in: the UI ability or the VPN extension ability. */
export type CoreRole = 'ui' | 'extension';

export interface CoreSessionInfo {
  socket: string;
  token: string;
}

export class CoreSession {
  /** Unix socket path the extension's listener uses. */
  static socketPath(filesDir: string): string {
    return filesDir + '/' + SOCKET_FILE_NAME;
  }

  /** Hand-over file path. */
  static path(filesDir: string): string {
    return filesDir + '/' + SESSION_FILE_NAME;
  }

  /** Writes the session file atomically. Returns false when the write failed. */
  static write(filesDir: string, socketPath: string, token: string): boolean {
    if (filesDir === '' || socketPath === '' || token === '') {
      return false;
    }
    const target = CoreSession.path(filesDir);
    const tmp = target + '.tmp';
    const info: CoreSessionInfo = { socket: socketPath, token: token };
    let text = '';
    try {
      text = JSON.stringify(info);
    } catch (err) {
      return false;
    }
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

  /** Reads the hand-over file; null when absent or malformed. */
  static read(filesDir: string): CoreSessionInfo | null {
    if (filesDir === '') {
      return null;
    }
    const target = CoreSession.path(filesDir);
    let text = '';
    try {
      if (!fs.accessSync(target)) {
        return null;
      }
      text = fs.readTextSync(target);
    } catch (err) {
      return null;
    }
    if (text === '') {
      return null;
    }
    try {
      const parsed = JSON.parse(text) as Record<string, Object>;
      if (parsed === null || parsed === undefined) {
        return null;
      }
      const socketRaw = parsed['socket'];
      const tokenRaw = parsed['token'];
      if (socketRaw === undefined || tokenRaw === undefined || socketRaw === null || tokenRaw === null) {
        return null;
      }
      const socketPath = String(socketRaw);
      const token = String(tokenRaw);
      if (socketPath === '' || token === '') {
        return null;
      }
      return { socket: socketPath, token: token };
    } catch (err) {
      return null;
    }
  }

  /** Removes the hand-over file (extension teardown). */
  static clear(filesDir: string): void {
    if (filesDir === '') {
      return;
    }
    try {
      const target = CoreSession.path(filesDir);
      if (fs.accessSync(target)) {
        fs.unlinkSync(target);
      }
    } catch (err) {
      // best effort
    }
    try {
      const tmp = CoreSession.path(filesDir) + '.tmp';
      if (fs.accessSync(tmp)) {
        fs.unlinkSync(tmp);
      }
    } catch (err) {
      // best effort
    }
  }

  /** Removes the listener socket file (extension teardown, before conn.destroy). */
  static clearSocket(filesDir: string): void {
    if (filesDir === '') {
      return;
    }
    try {
      const target = CoreSession.socketPath(filesDir);
      if (fs.accessSync(target)) {
        fs.unlinkSync(target);
      }
    } catch (err) {
      // best effort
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
