/**
 * Typed, JSON-file-backed preferences store (filesDir/prefs.json).
 *
 * Owned by WS1 (created for theme + locale prefs); WS2 extends it with the
 * settings pages' preferences. Values are plain JSON scalars (string, number,
 * boolean) under flat dotted keys, e.g. `theme.mode`, `locale`.
 *
 * Usage:
 *   SettingsStore.get().init(context.filesDir);
 *   SettingsStore.get().setString('locale', 'zh');
 *   const n: number = SettingsStore.get().getNumber('theme.textScale', 1.0);
 *   SettingsStore.get().flush();   // writes immediately on every set() as well
 */
import { fileIo as fs } from '@kit.CoreFileKit';

export type PrefValue = string | number | boolean;

export class SettingsStore {
  private static instance: SettingsStore | null = null;

  static get(): SettingsStore {
    if (SettingsStore.instance === null) {
      SettingsStore.instance = new SettingsStore();
    }
    return SettingsStore.instance;
  }

  private filesDir: string = '';
  private values: Map<string, PrefValue> = new Map<string, PrefValue>();
  private loaded: boolean = false;

  private path(): string {
    return this.filesDir + '/prefs.json';
  }

  /** Binds the store to a files dir and loads prefs.json (once per dir). */
  init(filesDir: string): void {
    if (filesDir === '' || (this.loaded && this.filesDir === filesDir)) {
      return;
    }
    this.filesDir = filesDir;
    this.load();
  }

  isReady(): boolean {
    return this.loaded;
  }

  private load(): void {
    this.values.clear();
    const text: string = this.readText();
    if (text !== '') {
      try {
        const parsed = JSON.parse(text) as Record<string, Object>;
        if (parsed !== null && typeof parsed === 'object') {
          const keys: string[] = Object.keys(parsed);
          for (let i = 0; i < keys.length; i++) {
            const key: string = keys[i];
            const v: Object = parsed[key];
            const tv: string = typeof v;
            if (tv === 'string') {
              this.values.set(key, v as string);
            } else if (tv === 'number') {
              this.values.set(key, v as number);
            } else if (tv === 'boolean') {
              this.values.set(key, v as boolean);
            }
          }
        }
      } catch (err) {
        // corrupt prefs.json: start from defaults instead of crashing
      }
    }
    this.loaded = true;
  }

  private readText(): string {
    try {
      if (this.filesDir === '' || !fs.accessSync(this.path())) {
        return '';
      }
      return fs.readTextSync(this.path());
    } catch (err) {
      return '';
    }
  }

  private save(): void {
    if (this.filesDir === '') {
      return;
    }
    try {
      const obj: Record<string, PrefValue> = {};
      this.values.forEach((v: PrefValue, k: string) => {
        obj[k] = v;
      });
      const file = fs.openSync(this.path(), fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      fs.writeSync(file.fd, JSON.stringify(obj));
      fs.closeSync(file);
    } catch (err) {
      // best effort; prefs stay in memory
    }
  }

  /** Writes pending state to disk (set() already persists; flush is for batch users). */
  flush(): void {
    this.save();
  }

  // ---- Typed accessors ----------------------------------------------------

  getString(key: string, def: string): string {
    const v: PrefValue | undefined = this.values.get(key);
    if (v !== undefined && typeof v === 'string') {
      return v as string;
    }
    return def;
  }

  getNumber(key: string, def: number): number {
    const v: PrefValue | undefined = this.values.get(key);
    if (v !== undefined && typeof v === 'number') {
      return v as number;
    }
    return def;
  }

  getBoolean(key: string, def: boolean): boolean {
    const v: PrefValue | undefined = this.values.get(key);
    if (v !== undefined && typeof v === 'boolean') {
      return v as boolean;
    }
    return def;
  }

  /** JSON-encoded string list (for users that need arrays without touching the type). */
  getJson(key: string, def: string): string {
    return this.getString(key, def);
  }

  has(key: string): boolean {
    return this.values.has(key);
  }

  setString(key: string, value: string): void {
    if (this.values.get(key) === value) {
      return;
    }
    this.values.set(key, value);
    this.save();
  }

  setNumber(key: string, value: number): void {
    if (this.values.get(key) === value) {
      return;
    }
    this.values.set(key, value);
    this.save();
  }

  setBoolean(key: string, value: boolean): void {
    if (this.values.get(key) === value) {
      return;
    }
    this.values.set(key, value);
    this.save();
  }

  remove(key: string): void {
    if (this.values.delete(key)) {
      this.save();
    }
  }

  keys(): string[] {
    const out: string[] = [];
    this.values.forEach((_v: PrefValue, k: string) => {
      out.push(k);
    });
    return out;
  }
}
