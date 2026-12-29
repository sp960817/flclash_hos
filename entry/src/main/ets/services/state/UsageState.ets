/**
 * UsageState (WS6, C12) — the local usage store that collects `usage.take`
 * batches from the core, persists them under filesDir and serves the usage page
 * (day / week / month bars, summary, rankings, detail).
 *
 * Model mirrors FlClash v0.9.7 database/usage.dart + providers/usage.dart:
 *   - every UsageEntry is folded into a bucket keyed by
 *       (local day, hour of day, direct, node, app, domain, host)
 *     holding up + down bytes. "node" stores 'DIRECT' for direct entries like
 *     FlClash's usage_records.node.
 *   - hours(day) / days(from,to) / ranking(dimension,...) / nameCount(...) /
 *     daysOf(dimension,name,...) are computed from the buckets on demand.
 *   - persisted as JSON at filesDir/usage/store.json (atomic temp + rename);
 *     days older than KEEP_DAYS are pruned so the file stays small.
 *
 * Collection contract (concord schema UsageBatch): the first `usage.take` starts
 * the recording, a batch is handed out again until `usage.ack {id}`, id 0 is the
 * empty batch, `usage.stop` ends the recording. We persist before acking.
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { AppStore } from '../AppStore';
import { FeatureHost, FeatureState } from './FeatureState';
import { UsageApi, UsageBatch, UsageEntry } from '../UsageApi';

export const KEEP_DAYS: number = 90;
const COLLECT_INTERVAL_MS: number = 15000;
const MAX_TAKES_PER_COLLECT: number = 8;

export type UsageDimension = 'app' | 'domain' | 'host' | 'node';

export class UsageSum {
  up: number = 0;
  down: number = 0;
  /** Bytes carried through a proxy node (FlClash UsageSum.proxy). */
  proxy: number = 0;
  /** Bytes carried directly (FlClash UsageSum.direct). */
  direct: number = 0;

  total(): number {
    return this.up + this.down;
  }

  add(other: UsageSum): void {
    this.up += other.up;
    this.down += other.down;
    this.proxy += other.proxy;
    this.direct += other.direct;
  }

  /** Share of the total carried through a proxy, rounded 0..100 (half up). */
  proxyPercent(): number {
    const t: number = this.total();
    if (t <= 0) {
      return 0;
    }
    return Math.floor((this.proxy * 200 + t) / (t * 2));
  }
}

/** Sum of a list of per-bar sums (FlClash usageSumOf). */
export function usageSumOf(list: UsageSum[]): UsageSum {
  const sum = new UsageSum();
  for (const item of list) {
    sum.add(item);
  }
  return sum;
}

export class UsageRank {
  name: string = '';
  up: number = 0;
  down: number = 0;

  total(): number {
    return this.up + this.down;
  }
}

export class UsageBucket {
  day: number = 0;
  hour: number = 0;
  app: string = '';
  domain: string = '';
  host: string = '';
  node: string = '';
  direct: boolean = false;
  up: number = 0;
  down: number = 0;
}

class UsageFile {
  version: number = 1;
  statsOn: boolean = true;
  buckets: UsageBucket[] = [];
}

export function usageDayOf(date: Date): number {
  return date.getFullYear() * 10000 + (date.getMonth() + 1) * 100 + date.getDate();
}

export function usageDayAt(ms: number): number {
  return usageDayOf(new Date(ms));
}

export class UsageRange {
  period: string = 'day';
  offset: number = 0;
  first: Date = new Date();
  last: Date = new Date();

  from(): number {
    return usageDayOf(this.first);
  }

  to(): number {
    return usageDayOf(this.last);
  }

  barCount(): number {
    if (this.period === 'day') {
      return 24;
    }
    if (this.period === 'week') {
      return 7;
    }
    const y: number = this.last.getFullYear();
    const m: number = this.last.getMonth();
    return new Date(y, m + 1, 0).getDate();
  }

  dateOfBar(index: number): Date {
    if (this.period === 'day') {
      return this.first;
    }
    return new Date(this.first.getFullYear(), this.first.getMonth(), this.first.getDate() + index);
  }

  /** FlClash models/usage_period.dart UsageRange(period, offset, today). */
  static of(period: string, offset: number, today: Date): UsageRange {
    const r = new UsageRange();
    r.period = period;
    r.offset = offset;
    const year: number = today.getFullYear();
    const month: number = today.getMonth();
    const day: number = today.getDate();
    if (period === 'week') {
      const weekday: number = today.getDay() === 0 ? 7 : today.getDay();
      r.first = new Date(year, month, day - weekday + 1 - 7 * offset);
      r.last = new Date(year, month, day - weekday + 7 - 7 * offset);
    } else if (period === 'month') {
      r.first = new Date(year, month - offset, 1);
      r.last = new Date(year, month - offset + 1, 0);
    } else {
      r.first = new Date(year, month, day - offset);
      r.last = new Date(year, month, day - offset);
    }
    return r;
  }

  label(): string {
    const pad = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    if (this.period === 'day') {
      return this.first.getFullYear().toString() + '-' + pad(this.first.getMonth() + 1) + '-' + pad(this.first.getDate());
    }
    if (this.period === 'month') {
      return this.first.getFullYear().toString() + '-' + pad(this.first.getMonth() + 1);
    }
    return pad(this.first.getMonth() + 1) + '-' + pad(this.first.getDate()) + ' ~ '
      + pad(this.last.getMonth() + 1) + '-' + pad(this.last.getDate());
  }
}

function bucketKey(day: number, hour: number, direct: boolean, node: string, app: string,
  domain: string, host: string): string {
  return day.toString() + '\u0001' + hour.toString() + '\u0001' + (direct ? '1' : '0') + '\u0001'
    + node + '\u0001' + app + '\u0001' + domain + '\u0001' + host;
}

function dimValue(b: UsageBucket, dim: UsageDimension): string {
  if (dim === 'app') {
    return b.app;
  }
  if (dim === 'domain') {
    return b.domain;
  }
  if (dim === 'host') {
    return b.host;
  }
  return b.node;
}

function containsIgnoreCase(haystack: string, needle: string): boolean {
  return haystack.toLowerCase().indexOf(needle.toLowerCase()) >= 0;
}

export class UsageState extends FeatureState {
  readonly key: string = 'usage';

  private static instance: UsageState | null = null;

  static ensure(): UsageState {
    if (UsageState.instance !== null) {
      return UsageState.instance;
    }
    const existing = AppStore.get().getFeature('usage');
    if (existing !== null && existing instanceof UsageState) {
      UsageState.instance = existing as UsageState;
      return UsageState.instance;
    }
    const created = new UsageState();
    UsageState.instance = created;
    AppStore.get().registerFeature(created);
    return created;
  }

  /** Recording on/off (FlClash appSetting.trafficStatistics). */
  statsOn: boolean = true;
  /** Bumped on every change so subscribed views can diff cheaply. */
  revision: number = 0;
  lastCollectAt: number = 0;
  lastCollectError: string = '';
  collecting: boolean = false;

  private buckets: Map<string, UsageBucket> = new Map<string, UsageBucket>();
  private host: FeatureHost | null = null;
  private api: UsageApi | null = null;
  private loaded: boolean = false;
  private foreground: boolean = true;
  // take() repeats an unacknowledged batch. Only fold it once per live recording.
  private pendingBatchId: number = 0;
  private session: number = 0;
  private timerId: number = -1;

  attach(host: FeatureHost): void {
    this.host = host;
    this.api = new UsageApi(host.core);
    this.ensureLoaded();
  }

  onCoreConnected(): void {
    this.ensureLoaded();
    // Even a background handover needs the first take to start recording.
    this.syncTimer();
    this.collectNow();
  }

  onForegroundChanged(active: boolean): void {
    this.foreground = active;
    this.syncTimer();
    if (active) {
      this.collectNow();
    }
  }

  private syncTimer(): void {
    if (!this.foreground || !this.statsOn || this.host === null || AppStore.get().coreState !== 'connected') {
      this.stopTimer();
    } else if (this.timerId < 0) {
      this.timerId = setInterval(() => {
        this.collectNow();
      }, COLLECT_INTERVAL_MS);
    }
  }

  private stopTimer(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  onCoreDisconnected(): void {
    this.session++;
    this.pendingBatchId = 0;
    this.collecting = false;
    this.stopTimer();
  }

  dispose(): void {
    this.onCoreDisconnected();
    this.host = null;
    this.api = null;
    if (UsageState.instance === this) {
      UsageState.instance = null;
    }
  }

  // ---- persistence ----------------------------------------------------------

  private storePath(): string {
    let dir: string = this.host !== null ? this.host.filesDir : '';
    if (dir === '') {
      dir = AppStore.get().filesDir;
    }
    if (dir === '') {
      return '';
    }
    return dir + '/usage/store.json';
  }

  ensureLoaded(): void {
    if (this.loaded) {
      return;
    }
    const path: string = this.storePath();
    if (path === '') {
      return;
    }
    try {
      const dir: string = path.substring(0, path.lastIndexOf('/'));
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir);
      }
      if (fs.accessSync(path)) {
        const text: string = fs.readTextSync(path);
        const parsed = JSON.parse(text) as UsageFile;
        if (parsed !== null && parsed !== undefined) {
          this.statsOn = parsed.statsOn !== false;
          const list: UsageBucket[] = parsed.buckets !== undefined ? parsed.buckets : [];
          for (const b of list) {
            const key: string = bucketKey(b.day, b.hour, b.direct, b.node, b.app, b.domain, b.host);
            this.buckets.set(key, b);
          }
          this.prune();
        }
      }
    } catch (err) {
      // corrupt or unreadable store: start empty (the file is rewritten on next ingest)
      this.buckets.clear();
    }
    this.loaded = true;
  }

  private prune(): void {
    const cutoff: number = usageDayAt(Date.now() - KEEP_DAYS * 24 * 3600 * 1000);
    const drop: string[] = [];
    this.buckets.forEach((b: UsageBucket, key: string) => {
      if (b.day < cutoff) {
        drop.push(key);
      }
    });
    for (const key of drop) {
      this.buckets.delete(key);
    }
  }

  /** Persists the store (temp + rename so a kill mid-write cannot truncate it). */
  persist(): void {
    this.writeStore();
  }

  private writeStore(): boolean {
    const path: string = this.storePath();
    if (path === '') {
      return false;
    }
    const file = new UsageFile();
    file.version = 1;
    file.statsOn = this.statsOn;
    const list: UsageBucket[] = [];
    this.buckets.forEach((b: UsageBucket) => {
      list.push(b);
    });
    file.buckets = list;
    const tmp: string = path + '.tmp';
    try {
      const f = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      try {
        fs.writeSync(f.fd, JSON.stringify(file));
      } finally {
        fs.closeSync(f);
      }
      fs.renameSync(tmp, path);
      return true;
    } catch (err) {
      return false;
    }
  }

  private render(): void {
    this.revision++;
    if (this.host !== null) {
      this.host.requestRender('usage');
    }
  }

  // ---- collection -----------------------------------------------------------

  /** usage.take → ingest → persist → usage.ack, repeated until the empty batch (id 0). */
  async collectNow(): Promise<void> {
    const store: AppStore = AppStore.get();
    if (this.collecting || !this.statsOn || store.coreState !== 'connected' || this.api === null) {
      return;
    }
    this.ensureLoaded();
    const session = this.session;
    const api = this.api;
    let changed = false;
    this.collecting = true;
    try {
      for (let i = 0; i < MAX_TAKES_PER_COLLECT; i++) {
        const batch: UsageBatch = await api.take();
        if (session !== this.session) {
          return;
        }
        if (batch.id === 0) {
          break;
        }
        if (this.pendingBatchId !== batch.id) {
          this.ingestBatch(batch);
          this.pendingBatchId = batch.id;
          changed = true;
        }
        if (!this.writeStore()) {
          throw new Error('usage persistence failed');
        }
        await api.ack(batch.id);
        if (session !== this.session) {
          return;
        }
        this.pendingBatchId = 0;
        if (!this.foreground) {
          break;
        }
      }
      this.lastCollectAt = Date.now();
      this.lastCollectError = '';
    } catch (err) {
      if (session !== this.session) {
        return;
      }
      this.lastCollectError = err instanceof Error ? err.message : 'collect failed';
    }
    this.collecting = false;
    if (changed) {
      this.render();
    }
  }

  /** usage.stop — ends the core-side recording (next take starts a new one). */
  async stopRecording(): Promise<void> {
    if (this.api === null) {
      return;
    }
    try {
      await this.api.stop();
    } catch (err) {
      // core gone: nothing to stop
    }
  }

  setStatsOn(value: boolean): void {
    if (value === this.statsOn) {
      return;
    }
    this.statsOn = value;
    this.syncTimer();
    this.persist();
    if (!value) {
      this.session++;
      this.pendingBatchId = 0;
      this.collecting = false;
      this.stopRecording();
    } else {
      this.collectNow();
    }
    this.render();
  }

  /** Folds one core batch into the local buckets. */
  ingestBatch(batch: UsageBatch): void {
    for (const entry of batch.entries) {
      this.ingestEntry(entry);
    }
    this.prune();
  }

  private ingestEntry(entry: UsageEntry): void {
    if (entry.slot <= 0 || (entry.up <= 0 && entry.down <= 0)) {
      return;
    }
    const d: Date = new Date(entry.slot);
    const day: number = usageDayOf(d);
    const hour: number = d.getHours();
    const node: string = entry.direct ? 'DIRECT' : entry.node;
    const key: string = bucketKey(day, hour, entry.direct, node, entry.app, entry.domain, entry.host);
    let b: UsageBucket | undefined = this.buckets.get(key);
    if (b === undefined) {
      b = new UsageBucket();
      b.day = day;
      b.hour = hour;
      b.app = entry.app;
      b.domain = entry.domain;
      b.host = entry.host;
      b.node = node;
      b.direct = entry.direct;
      b.up = entry.up;
      b.down = entry.down;
      this.buckets.set(key, b);
    } else {
      b.up += entry.up;
      b.down += entry.down;
    }
  }

  // ---- queries (FlClash database/usage.dart) --------------------------------

  recorded(): boolean {
    return this.buckets.size > 0;
  }

  private addBucket(s: UsageSum, b: UsageBucket): void {
    s.up += b.up;
    s.down += b.down;
    const bytes: number = b.up + b.down;
    if (b.direct) {
      s.direct += bytes;
    } else {
      s.proxy += bytes;
    }
  }

  private sumWhere(pred: (b: UsageBucket) => boolean): UsageSum {
    const sum = new UsageSum();
    this.buckets.forEach((b: UsageBucket) => {
      if (pred(b)) {
        this.addBucket(sum, b);
      }
    });
    return sum;
  }

  /** One sum for each hour 0..23 of `day`. */
  hours(day: number): Map<number, UsageSum> {
    const out: Map<number, UsageSum> = new Map<number, UsageSum>();
    this.buckets.forEach((b: UsageBucket) => {
      if (b.day !== day) {
        return;
      }
      let s: UsageSum | undefined = out.get(b.hour);
      if (s === undefined) {
        s = new UsageSum();
        out.set(b.hour, s);
      }
      this.addBucket(s, b);
    });
    return out;
  }

  /** One sum for each day in [from, to] that has data. */
  days(from: number, to: number): Map<number, UsageSum> {
    const out: Map<number, UsageSum> = new Map<number, UsageSum>();
    this.buckets.forEach((b: UsageBucket) => {
      if (b.day < from || b.day > to) {
        return;
      }
      let s: UsageSum | undefined = out.get(b.day);
      if (s === undefined) {
        s = new UsageSum();
        out.set(b.day, s);
      }
      this.addBucket(s, b);
    });
    return out;
  }

  total(from: number, to: number): UsageSum {
    return this.sumWhere((b: UsageBucket) => b.day >= from && b.day <= to);
  }

  /** One sum for every bar of `range` (hours for day, days otherwise). */
  bars(range: UsageRange): UsageSum[] {
    const out: UsageSum[] = [];
    if (range.period === 'day') {
      const hours: Map<number, UsageSum> = this.hours(range.from());
      for (let hour = 0; hour < range.barCount(); hour++) {
        const s: UsageSum | undefined = hours.get(hour);
        const item = new UsageSum();
        if (s !== undefined) {
          item.add(s);
        }
        out.push(item);
      }
      return out;
    }
    const days: Map<number, UsageSum> = this.days(range.from(), range.to());
    for (let i = 0; i < range.barCount(); i++) {
      const key: number = usageDayOf(range.dateOfBar(i));
      const s: UsageSum | undefined = days.get(key);
      const item = new UsageSum();
      if (s !== undefined) {
        item.add(s);
      }
      out.push(item);
    }
    return out;
  }

  private matchTerms(b: UsageBucket, dim: UsageDimension, terms: string[]): boolean {
    if (terms.length === 0) {
      return true;
    }
    // FlClash searches the name column in SQLite (LIKE %term%); apps/nodes are
    // also searched by their shown label, which is the name here.
    const name: string = dimValue(b, dim);
    for (const term of terms) {
      if (!containsIgnoreCase(name, term)) {
        return false;
      }
    }
    return true;
  }

  /**
   * Largest first; the unknown name ('') comes last; ties by name.
   * `terms` keeps rows whose name contains every term (ASCII case aside).
   */
  ranking(dim: UsageDimension, from: number, to: number, terms: string[] = [], limit: number = 0): UsageRank[] {
    const map: Map<string, UsageRank> = new Map<string, UsageRank>();
    this.buckets.forEach((b: UsageBucket) => {
      if (b.day < from || b.day > to) {
        return;
      }
      if (!this.matchTerms(b, dim, terms)) {
        return;
      }
      const key: string = dimValue(b, dim);
      let row: UsageRank | undefined = map.get(key);
      if (row === undefined) {
        row = new UsageRank();
        row.name = key;
        map.set(key, row);
      }
      row.up += b.up;
      row.down += b.down;
    });
    return this.sortedRanks(map, limit);
  }

  private sortedRanks(map: Map<string, UsageRank>, limit: number): UsageRank[] {
    const rows: UsageRank[] = [];
    map.forEach((r: UsageRank) => {
      rows.push(r);
    });
    rows.sort((a: UsageRank, b: UsageRank) => {
      const ay: number = a.name === '' ? 1 : 0;
      const by: number = b.name === '' ? 1 : 0;
      if (ay !== by) {
        return ay - by;
      }
      const diff: number = b.total() - a.total();
      if (diff !== 0) {
        return diff;
      }
      return a.name < b.name ? -1 : (a.name > b.name ? 1 : 0);
    });
    if (limit > 0 && rows.length > limit) {
      return rows.slice(0, limit);
    }
    return rows;
  }

  /** Ranking restricted to one name (a detail page's sub-kind breakdown). */
  rankingWithin(dim: UsageDimension, withinDim: UsageDimension, withinName: string, from: number,
    to: number, limit: number = 0): UsageRank[] {
    const map: Map<string, UsageRank> = new Map<string, UsageRank>();
    this.buckets.forEach((b: UsageBucket) => {
      if (b.day < from || b.day > to || dimValue(b, withinDim) !== withinName) {
        return;
      }
      const key: string = dimValue(b, dim);
      let row: UsageRank | undefined = map.get(key);
      if (row === undefined) {
        row = new UsageRank();
        row.name = key;
        map.set(key, row);
      }
      row.up += b.up;
      row.down += b.down;
    });
    return this.sortedRanks(map, limit);
  }

  nameCount(dim: UsageDimension, from: number, to: number): number {
    const names: Set<string> = new Set<string>();
    this.buckets.forEach((b: UsageBucket) => {
      if (b.day >= from && b.day <= to) {
        names.add(dimValue(b, dim));
      }
    });
    return names.size;
  }

  /** Per-day sums for buckets matching `dim` == `name` in [from, to]. */
  daysOf(dim: UsageDimension, name: string, from: number, to: number): Map<number, UsageSum> {
    const out: Map<number, UsageSum> = new Map<number, UsageSum>();
    this.buckets.forEach((b: UsageBucket) => {
      if (b.day < from || b.day > to || dimValue(b, dim) !== name) {
        return;
      }
      let s: UsageSum | undefined = out.get(b.day);
      if (s === undefined) {
        s = new UsageSum();
        out.set(b.day, s);
      }
      this.addBucket(s, b);
    });
    return out;
  }

  /** Last `count` days' sums, oldest first (usage-today card: 7 days). */
  recent(count: number): UsageSum[] {
    const now: Date = new Date();
    const out: UsageSum[] = [];
    const start: Date = new Date(now.getFullYear(), now.getMonth(), now.getDate() - (count - 1));
    const map: Map<number, UsageSum> = this.days(usageDayOf(start), usageDayOf(now));
    for (let i = 0; i < count; i++) {
      const key: number = usageDayOf(new Date(start.getFullYear(), start.getMonth(), start.getDate() + i));
      const s: UsageSum | undefined = map.get(key);
      const item = new UsageSum();
      if (s !== undefined) {
        item.add(s);
      }
      out.push(item);
    }
    return out;
  }

  /** Today's sum. */
  today(): UsageSum {
    const key: number = usageDayOf(new Date());
    const s: UsageSum | undefined = this.days(key, key).get(key);
    const out = new UsageSum();
    if (s !== undefined) {
      out.add(s);
    }
    return out;
  }

  /** Removes everything (usage page "clear local data" — local only). */
  clearLocal(): void {
    this.buckets.clear();
    this.persist();
    this.render();
  }
}
