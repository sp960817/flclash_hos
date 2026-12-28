import { AppStore } from '../services/AppStore';
import { RuleItem } from '../services/Models';

@Component
export struct RulesView {
  @State rules: RuleItem[] = [];
  @State keyword: string = '';
  @State coreConnected: boolean = false;
  @State loading: boolean = false;
  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.unsub = this.store.subscribe(() => {
      this.sync();
    });
    this.sync();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  sync(): void {
    this.rules = this.store.rules.slice();
    this.coreConnected = this.store.coreState === 'connected';
  }

  private filtered(): RuleItem[] {
    const kw = this.keyword.trim().toLowerCase();
    if (kw === '') {
      return this.rules;
    }
    return this.rules.filter((r: RuleItem) =>
    r.type.toLowerCase().indexOf(kw) >= 0 || r.payload.toLowerCase().indexOf(kw) >= 0 ||
    r.proxy.toLowerCase().indexOf(kw) >= 0);
  }

  private async reload(): Promise<void> {
    this.loading = true;
    this.store.rules = await this.store.core.listRules();
    this.store.notify();
    this.loading = false;
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Search({ placeholder: '搜索规则类型 / 匹配内容 / 策略', value: this.keyword })
          .layoutWeight(1)
          .height(40)
          .onChange((value: string) => {
            this.keyword = value;
          })
        Button(this.loading ? '…' : '刷新')
          .height(40).fontSize(13)
          .backgroundColor($r('app.color.surface_secondary')).fontColor($r('app.color.primary_text'))
          .onClick(() => {
            this.reload();
          })
      }.width('100%').padding({ left: 16, right: 16, top: 10 })

      if (!this.coreConnected) {
        Text('内核未连接：应用配置后这里会显示规则列表')
          .fontSize(13).fontColor($r('app.color.secondary_text'))
          .padding({ left: 16, right: 16, top: 8 }).width('100%')
      }
      if (this.rules.length > 0) {
        Text('共 ' + this.rules.length.toString() + ' 条规则，匹配 ' + this.filtered().length.toString() + ' 条')
          .fontSize(11).fontColor($r('app.color.secondary_text'))
          .padding({ left: 16, right: 16 }).width('100%')
      }
      List({ space: 6 }) {
        ForEach(this.filtered(), (rule: RuleItem) => {
          ListItem() {
            Row({ space: 8 }) {
              Text(rule.index.toString()).fontSize(11).fontColor($r('app.color.secondary_text')).width(36)
              Column({ space: 2 }) {
                Text(rule.type).fontSize(13).fontColor($r('app.color.primary_text'))
                Text(rule.payload === '' ? '(no payload)' : rule.payload)
                  .fontSize(12).fontColor($r('app.color.secondary_text'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              Text(rule.proxy === '' ? 'DIRECT' : rule.proxy)
                .fontSize(12).fontColor($r('app.color.accent'))
            }
            .width('100%')
            .padding(10)
            .backgroundColor($r('app.color.card'))
            .borderRadius(10)
          }
        }, (rule: RuleItem) => rule.index.toString() + rule.type + rule.payload)
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: 16, right: 16, bottom: 16 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.window_background'))
  }
}
