/**
 * ConfigApi — typed helpers over the concord config RPCs (WS2).
 *
 * Every call goes through `ConcordCore.get().request(method, params)` (the WS0
 * extension point; this file never edits ConcordCore.ets). Rejections are
 * `RpcError` — branch on `err.kind`.
 *
 * Mapped RPCs (concord pin 75f4014 schema/api.json):
 *   config.general   → GeneralState
 *   config.patch     → ChangeSeq {seq}   (ConfigPatchParams: 21 optional fields)
 *   config.validate  → ConfigValidateResult {issues: Issue[]}
 */
import { ConcordCore } from './ConcordCore';
import { RpcParams } from './JsonRpc';
import { GeneralState, parseGeneralState, RpcError, asRecord, asObjectArray, recStr, recOptStr,
  recOptNum } from './models/CoreModels';

/** ConfigValidateResult.issue (crates/proto Issue). */
export class ConfigIssue {
  path: string = '';
  line: number = -1;
  column: number = -1;
  message: string = '';
}

export class ConfigApi {
  /** `config.general` → parsed GeneralState (the settings in force). */
  static async general(): Promise<GeneralState | null> {
    const res: Object | null = await ConcordCore.get().request('config.general');
    return parseGeneralState(res);
  }

  /**
   * `config.patch` — sends only the fields present in `patch` (an absent field
   * keeps the value in force). Returns the new `seq`, or -1 when the core did
   * not answer with a ChangeSeq.
   */
  static async patch(patch: Record<string, Object>): Promise<number> {
    const params: RpcParams = {};
    const keys: string[] = Object.keys(patch);
    for (let i = 0; i < keys.length; i++) {
      params[keys[i]] = patch[keys[i]];
    }
    const res: Object | null = await ConcordCore.get().request('config.patch', params);
    const rec = asRecord(res);
    if (rec === null) {
      return -1;
    }
    const seq: number | undefined = recOptNum(rec, 'seq');
    return seq !== undefined ? seq : -1;
  }

  /**
   * `config.validate {profile: {path}}` — validates a profile file inside the
   * core's home directory (no apply). `path` must stay inside the core home.
   */
  static async validate(profilePath: string): Promise<ConfigIssue[]> {
    const profile: Record<string, Object> = { 'path': profilePath };
    const params: RpcParams = { 'profile': profile };
    const res: Object | null = await ConcordCore.get().request('config.validate', params);
    const out: ConfigIssue[] = [];
    const rec = asRecord(res);
    if (rec === null) {
      return out;
    }
    const items: Object[] = asObjectArray(rec['issues']);
    for (let i = 0; i < items.length; i++) {
      const r = asRecord(items[i]);
      if (r === null) {
        continue;
      }
      const issue: ConfigIssue = new ConfigIssue();
      const p: string | undefined = recOptStr(r, 'path');
      const line: number | undefined = recOptNum(r, 'line');
      const column: number | undefined = recOptNum(r, 'column');
      issue.path = p !== undefined ? p : '';
      issue.line = line !== undefined ? line : -1;
      issue.column = column !== undefined ? column : -1;
      issue.message = recStr(r, 'message', '');
      out.push(issue);
    }
    return out;
  }

  /** True when `err` is an RpcError with `kind === 'unavailable'` (core not connected). */
  static isUnavailable(err: Object): boolean {
    if (err instanceof RpcError) {
      return err.kind === 'unavailable';
    }
    return false;
  }

  /** Human message for a rejected config call (RpcError carries kind + message). */
  static describeError(err: Object): string {
    if (err instanceof RpcError) {
      const kind: string = err.kind !== '' ? err.kind : 'error';
      return kind + ': ' + err.message;
    }
    if (err instanceof Error) {
      return err.message;
    }
    return String(err);
  }
}
