/** Replace a filtered snapshot in one notification. LazyForEach creates only visible and cached rows. */
export class LiveListSource<T> implements IDataSource {
  private rows: T[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.rows.length;
  }

  getData(index: number): T {
    return this.rows[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const index = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  replace(rows: T[]): void {
    this.rows = rows;
    for (const listener of this.listeners.slice()) {
      listener.onDataReloaded();
    }
  }
}
