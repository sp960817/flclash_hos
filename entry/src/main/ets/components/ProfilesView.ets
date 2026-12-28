import { AppStore } from '../services/AppStore';
import { ProfileItem, formatTime } from '../services/Models';

@Component
export struct ProfilesView {
  @State profiles: ProfileItem[] = [];
  @State selectedId: string = '';
  @State coreConnected: boolean = false;
  @State nameInput: string = '';
  @State urlInput: string = '';
  @State contentInput: string = '';
  @State message: string = '';
  @State busy: boolean = false;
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
    this.profiles = this.store.profiles.slice();
    this.selectedId = this.store.selectedProfileId;
    this.coreConnected = this.store.coreState === 'connected';
  }

  private async importFromUrl(): Promise<void> {
    const url = this.urlInput.trim();
    if (url === '') {
      this.message = '请输入订阅链接';
      return;
    }
    this.busy = true;
    this.message = '下载订阅中…';
    const name = this.nameInput.trim() === '' ? '订阅 ' + (this.profiles.length + 1).toString() : this.nameInput.trim();
    const ok = await this.store.addProfileFromUrl(name, url);
    this.message = ok ? '已导入：' + name : '下载失败，请检查链接或网络';
    if (ok) {
      this.nameInput = '';
      this.urlInput = '';
    }
    this.busy = false;
  }

  private importFromContent(): void {
    const content = this.contentInput.trim();
    if (content === '') {
      this.message = '请粘贴配置内容（Clash YAML / 链接）';
      return;
    }
    const name = this.nameInput.trim() === '' ? '本地配置 ' + (this.profiles.length + 1).toString() : this.nameInput.trim();
    this.store.addProfileFromContent(name, content, 'inline', '');
    this.message = '已导入：' + name;
    this.nameInput = '';
    this.contentInput = '';
  }

  private async selectProfile(item: ProfileItem): Promise<void> {
    this.busy = true;
    this.message = '';
    const ok = await this.store.applyProfile(item.id);
    this.message = ok ? '已应用配置：' + item.name : '已选择 ' + item.name + '（内核未连接或应用失败）';
    this.busy = false;
  }

  private async updateProfile(item: ProfileItem): Promise<void> {
    this.busy = true;
    this.message = '更新中…';
    const ok = await this.store.updateProfile(item.id);
    this.message = ok ? '已更新：' + item.name : '更新失败：' + item.name;
    this.busy = false;
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        if (!this.coreConnected) {
          Text('内核未连接：导入和选择会保存在本机，应用配置需要已连接的内核')
            .fontSize(12).fontColor($r('app.color.secondary_text'))
            .width('100%')
        }
        // --- import card ---
        Column({ space: 8 }) {
          Text('导入配置').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.primary_text')).width('100%')
          TextInput({ placeholder: '配置名称（可选）', text: this.nameInput })
            .height(40)
            .onChange((value: string) => {
              this.nameInput = value;
            })
          TextInput({ placeholder: '订阅 URL (https://…)', text: this.urlInput })
            .height(40)
            .onChange((value: string) => {
              this.urlInput = value;
            })
          Row({ space: 8 }) {
            Button('从 URL 导入')
              .height(38).fontSize(13).layoutWeight(1)
              .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
              .enabled(!this.busy)
              .onClick(() => {
                this.importFromUrl();
              })
          }.width('100%')
          TextArea({ placeholder: '或粘贴本地配置内容（YAML / 分享链接）', text: this.contentInput })
            .height(80)
            .onChange((value: string) => {
              this.contentInput = value;
            })
          Button('从内容导入')
            .height(38).fontSize(13).width('100%')
            .backgroundColor($r('app.color.surface_secondary')).fontColor($r('app.color.primary_text'))
            .onClick(() => {
              this.importFromContent();
            })
          if (this.message !== '') {
            Text(this.message).fontSize(12).fontColor($r('app.color.accent')).width('100%')
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.card'))
        .borderRadius(16)

        // --- profile list ---
        if (this.profiles.length === 0) {
          Text('还没有配置，先导入一个订阅或本地配置吧').fontSize(13).fontColor($r('app.color.secondary_text'))
            .width('100%').padding({ top: 12 })
        }
        ForEach(this.profiles, (item: ProfileItem) => {
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Column({ space: 2 }) {
                Text(item.name).fontSize(15).fontColor($r('app.color.primary_text'))
                Text(item.type + ' · 更新于 ' + formatTime(item.updatedAt)).fontSize(11).fontColor($r('app.color.secondary_text'))
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              if (item.id === this.selectedId) {
                Text('使用中').fontSize(11).fontColor($r('app.color.connected'))
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .backgroundColor($r('app.color.connected_surface')).borderRadius(6)
              }
            }.width('100%')
            Row({ space: 8 }) {
              Button(item.id === this.selectedId ? '重新应用' : '选择并应用')
                .height(32).fontSize(12).layoutWeight(1)
                .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
                .enabled(!this.busy)
                .onClick(() => {
                  this.selectProfile(item);
                })
              Button('更新')
                .height(32).fontSize(12)
                .backgroundColor($r('app.color.surface_secondary')).fontColor($r('app.color.primary_text'))
                .enabled(!this.busy)
                .onClick(() => {
                  this.updateProfile(item);
                })
              Button('删除')
                .height(32).fontSize(12)
                .backgroundColor($r('app.color.surface_secondary')).fontColor($r('app.color.error_text'))
                .onClick(() => {
                  this.store.deleteProfile(item.id);
                })
            }.width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor($r('app.color.card'))
          .borderRadius(14)
        }, (item: ProfileItem) => item.id)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.window_background'))
    .align(Alignment.Top)
  }
}
