/**
 * UsageApi (WS6, C12) — the core's usage recording (`usage.take` / `usage.ack` /
 * `usage.stop`, concord pin schema $defs/UsageBatch).
 *
 *   usage.take {}      → UsageBatch {id: u64, entries: UsageEntry[]}; id 0 = nothing to take
 *   usage.ack {id}     → {}  (the batch is given again until acked)
 *   usage.stop {}      → {}  (ends the recording)
 *
 * `slot` is Unix milliseconds at which a 15-minute slot starts; `app` is the
 * owning process ('' when none was looked up); `direct` says the exit dialed the
 * destination itself. A batch is given again until acked, so callers must
 * persist before acking.
 */
import { ConcordCore, Params } from './ConcordCore';
import { asObjectArray, asRecord, recBool, recNum, recStr } from './models/CoreModels';

export interface UsageEntry {
  slot: number;
  app: string;
  domain: string;
  host: string;
  node: string;
  direct: boolean;
  up: number;
  down: number;
}

export interface UsageBatch {
  id: number;
  entries: UsageEntry[];
}

export function parseUsageEntry(value: Object | null): UsageEntry | null {
  const rec = asRecord(value);
  if (rec === null) {
    return null;
  }
  return {
    slot: recNum(rec, 'slot', 0),
    app: recStr(rec, 'app', ''),
    domain: recStr(rec, 'domain', ''),
    host: recStr(rec, 'host', ''),
    node: recStr(rec, 'node', ''),
    direct: recBool(rec, 'direct', false),
    up: recNum(rec, 'up', 0),
    down: recNum(rec, 'down', 0)
  };
}

export function parseUsageBatch(value: Object | null): UsageBatch {
  const rec = asRecord(value);
  if (rec === null) {
    return { id: 0, entries: [] };
  }
  const rawEntries = asObjectArray(rec['entries']);
  const entries: UsageEntry[] = [];
  for (const raw of rawEntries) {
    const entry = parseUsageEntry(raw);
    if (entry !== null) {
      entries.push(entry);
    }
  }
  return { id: recNum(rec, 'id', 0), entries: entries };
}

export class UsageApi {
  private core: ConcordCore;

  constructor(core?: ConcordCore) {
    this.core = core !== undefined ? core : ConcordCore.get();
  }

  /** usage.take — first call starts the recording. id 0 means the batch is empty. */
  async take(): Promise<UsageBatch> {
    const result = await this.core.request('usage.take', new Params().build(), 15000);
    return parseUsageBatch(result);
  }

  /** usage.ack {id} — after the batch has been persisted locally. */
  async ack(id: number): Promise<void> {
    await this.core.request('usage.ack', new Params().set('id', id).build(), 10000);
  }

  /** usage.stop — ends the recording (the next take starts a new one). */
  async stop(): Promise<void> {
    await this.core.request('usage.stop', new Params().build(), 10000);
  }
}
