import { fileIo as fs } from '@kit.CoreFileKit';

// Each process is the sole writer of its own two segments. No shared cursor,
// read/modify/write or lock held by a frozen UI. Only event codes and counters.
const LIMIT = 48 * 1024;
export type VpnEvent = 'extCreate' | 'extDestroy' | 'startFailed' | 'tunReady' | 'tunStop' |
  'stopFailed' | 'tunSample' | 'sampleFailed' | 'protectTotal' | 'protectDenied' | 'processDenied' |
  'netFailed' | 'netReady' | 'netOffline' | 'netUpdate' | 'netRetry' | 'wake' | 'resolverFailed' |
  'ipcUp' | 'ipcDown' | 'engineRunning' | 'engineIdle' | 'uiExit' | 'uiDestroy' | 'uiLost' | 'uiAttachFailed' |
  'keepRequest' | 'keepGranted' | 'keepCancel' | 'keepError' | 'keepPermission' |
  'keepLocation' | 'keepRelease' | 'keepStopError' | 'keepTimeout' |
  'auditBlock' | 'auditTimeout' | 'auditResume' | 'ipcRebuild' | 'coreRestart' | 'appExit' |
  'fdSample' | 'fdKinds' | 'fdTcp';

export interface VpnRecord {
  time: number;
  id: number;
  event: VpnEvent;
  values: number[];
}

export class VpnDiagnostics {
  private static dir = '';
  private static writer = '';
  private static id = 0;

  static init(dir: string, extension: boolean, id: number = 0): void {
    VpnDiagnostics.dir = dir;
    VpnDiagnostics.writer = extension ? 'vpn-ext' : 'vpn-ui';
    VpnDiagnostics.id = id;
  }

  static attach(id: number): void {
    VpnDiagnostics.id = id;
  }

  static session(): number {
    return VpnDiagnostics.id;
  }

  static record(event: VpnEvent, values: number[] = [], session: number = VpnDiagnostics.id): void {
    if (!VpnDiagnostics.dir) {
      return;
    }
    try {
      const path = VpnDiagnostics.dir + '/' + VpnDiagnostics.writer + '.log';
      const row: VpnRecord = { time: Date.now(), id: Number.isSafeInteger(session) ? session : 0, event: event,
        values: values.slice(0, 6).map((n: number) => Number.isSafeInteger(n) ? n : -1) };
      // Leading newline isolates any partial record left by abrupt termination.
      const line = '\n' + JSON.stringify(row);
      if (fs.accessSync(path) && fs.statSync(path).size + line.length > LIMIT) {
        fs.renameSync(path, path + '.old');
      }
      const file = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.APPEND | fs.OpenMode.WRITE_ONLY);
      try {
        let offset = 0;
        while (offset < line.length) {
          const written = fs.writeSync(file.fd, line.slice(offset));
          if (written <= 0) {
            break;
          }
          offset += written;
        }
        fs.fdatasyncSync(file.fd);
      } finally {
        fs.closeSync(file);
      }
    } catch {
      // Storage errors must never prevent the VPN from starting or stopping.
    }
  }

  static recent(): VpnRecord[] {
    const rows: VpnRecord[] = [];
    for (const name of ['vpn-ext.log.old', 'vpn-ext.log', 'vpn-ui.log.old', 'vpn-ui.log']) {
      try {
        const lines = fs.readTextSync(VpnDiagnostics.dir + '/' + name).split('\n');
        for (const line of lines) {
          if (!line) {
            continue;
          }
          try {
            const row = JSON.parse(line) as VpnRecord;
            if (Number.isSafeInteger(row.time) && Number.isSafeInteger(row.id) &&
              typeof row.event === 'string' && /^[a-zA-Z]{1,24}$/.test(row.event) &&
              Array.isArray(row.values) && row.values.every((v: number) => Number.isSafeInteger(v))) {
              rows.push(row);
            }
          } catch {
            // Incomplete tail while the other process is writing.
          }
        }
      } catch {
        // Segment not created yet or being rotated.
      }
    }
    return rows.reverse().sort((a: VpnRecord, b: VpnRecord) => b.time - a.time);
  }
}
