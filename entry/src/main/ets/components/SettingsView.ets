import { AppStore } from '../services/AppStore';
import { AppSettings } from '../services/Models';

@Component
export struct SettingsView {
  @State tunEnabled: boolean = true;
  @State dnsServer: string = '223.5.5.5';
  @State mixedPort: string = '7890';
  @State themeMode: string = 'system';
  @State language: string = 'zh_CN';
  @State mtu: string = '9000';
  @State ipv4Address: string = '172.19.0.1';
  @State ipv6Enabled: boolean = true;
  @State coreConnected: boolean = false;
  @State coreDetail: string = '';
  @State message: string = '';
  private store: AppStore = AppStore.get();
  private unsub: (() => void) | null = null;

  aboutToAppear(): void {
    this.unsub = this.store.subscribe(() => {
      this.syncStatus();
    });
    this.load();
  }

  aboutToDisappear(): void {
    if (this.unsub !== null) {
      this.unsub();
      this.unsub = null;
    }
  }

  private load(): void {
    const s: AppSettings = this.store.settings;
    this.tunEnabled = s.tunEnabled;
    this.dnsServer = s.dnsServer;
    this.mixedPort = s.mixedPort.toString();
    this.themeMode = s.themeMode;
    this.language = s.language;
    this.mtu = s.mtu.toString();
    this.ipv4Address = s.ipv4Address;
    this.ipv6Enabled = s.ipv6Enabled;
    this.syncStatus();
  }

  private syncStatus(): void {
    this.coreConnected = this.store.coreState === 'connected';
    this.coreDetail = this.store.coreDetail;
  }

  private save(): void {
    const portNum = Number(this.mixedPort);
    const mtuNum = Number(this.mtu);
    const next: AppSettings = {
      tunEnabled: this.tunEnabled,
      dnsServer: this.dnsServer.trim() === '' ? '223.5.5.5' : this.dnsServer.trim(),
      mixedPort: isFinite(portNum) && portNum > 0 && portNum < 65536 ? Math.floor(portNum) : 7890,
      themeMode: this.themeMode,
      language: this.language,
      mtu: isFinite(mtuNum) && mtuNum >= 1280 && mtuNum <= 65535 ? Math.floor(mtuNum) : 9000,
      ipv4Address: this.ipv4Address.trim() === '' ? '172.19.0.1' : this.ipv4Address.trim(),
      ipv6Enabled: this.ipv6Enabled
    };
    this.store.updateSettings(next);
    this.message = '设置已保存（TUN 地址/MTU/DNS 于下次连接时生效）';
  }

  private async patchGeneral(): Promise<void> {
    if (!this.coreConnected) {
      this.message = '内核未连接，无法下发设置';
      return;
    }
    try {
      // ConfigPatchParams (concord schema/api.json): tun:{enable}, mixedPort (u16), ipv6.
      // DNS servers are not patchable; the DNS field is used as the TUN DNS handed to tun.start.
      const tun: Record<string, Object> = { 'enable': this.tunEnabled };
      const portNum = Number(this.mixedPort);
      const patch: Record<string, Object> = {
        'tun': tun,
        'mixedPort': isFinite(portNum) && portNum >= 0 && portNum <= 65535 ? Math.floor(portNum) : 7890,
        'ipv6': this.ipv6Enabled
      };
      await this.store.core.patchConfig(patch);
      this.message = '已下发到内核（TUN 开关 / 混合端口 / IPv6）';
    } catch (err) {
      this.message = err instanceof Error ? err.message : '下发失败';
    }
  }

  private async clearDns(): Promise<void> {
    try {
      await this.store.core.clearDnsCache();
      this.message = 'DNS 缓存已清除';
    } catch (err) {
      this.message = '清除失败（内核未连接）';
    }
  }

  private chooseTheme(mode: string): void {
    this.themeMode = mode;
    this.save();
  }

  private chooseLanguage(lang: string): void {
    this.language = lang;
    this.save();
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Column({ space: 8 }) {
          Text('内核').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.primary_text')).width('100%')
          Row() {
            Text('状态').fontSize(13).fontColor($r('app.color.secondary_text'))
            Blank()
            Text(this.coreConnected ? '已连接' : (this.coreDetail === '' ? '未连接' : this.coreDetail))
              .fontSize(13).fontColor(this.coreConnected ? $r('app.color.connected') : $r('app.color.secondary_text'))
          }.width('100%')
          Row() {
            Text('引擎').fontSize(13).fontColor($r('app.color.secondary_text'))
            Blank()
            Text(this.store.general !== null && this.store.general.mode !== undefined ? this.store.general.mode : '--')
              .fontSize(13).fontColor($r('app.color.primary_text'))
          }.width('100%')
          Row({ space: 8 }) {
            Button('启动引擎').height(34).fontSize(12).layoutWeight(1)
              .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
              .onClick(async () => {
                const ok = await this.store.core.engineStart();
                this.message = ok ? '引擎已启动' : '启动失败（内核未连接）';
              })
            Button('停止引擎').height(34).fontSize(12).layoutWeight(1)
              .backgroundColor($r('app.color.surface_secondary')).fontColor($r('app.color.primary_text'))
              .onClick(async () => {
                const ok = await this.store.core.engineStop();
                this.message = ok ? '引擎已停止' : '停止失败（内核未连接）';
              })
            Button('清除 DNS').height(34).fontSize(12).layoutWeight(1)
              .backgroundColor($r('app.color.surface_secondary')).fontColor($r('app.color.primary_text'))
              .onClick(() => {
                this.clearDns();
              })
          }.width('100%')
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.card'))
        .borderRadius(16)

        Column({ space: 8 }) {
          Text('TUN').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.primary_text')).width('100%')
          Row() {
            Text('启用 TUN').fontSize(14).fontColor($r('app.color.primary_text'))
            Blank()
            Toggle({ type: ToggleType.Switch, isOn: this.tunEnabled })
              .onChange((isOn: boolean) => {
                this.tunEnabled = isOn;
                this.save();
              })
          }.width('100%')
          Row() {
            Text('IPv6').fontSize(14).fontColor($r('app.color.primary_text'))
            Blank()
            Toggle({ type: ToggleType.Switch, isOn: this.ipv6Enabled })
              .onChange((isOn: boolean) => {
                this.ipv6Enabled = isOn;
                this.save();
              })
          }.width('100%')
          Row() {
            Text('TUN 地址').fontSize(14).fontColor($r('app.color.primary_text')).width(90)
            TextInput({ text: this.ipv4Address }).height(38).layoutWeight(1)
              .onChange((value: string) => {
                this.ipv4Address = value;
              })
          }.width('100%')
          Row() {
            Text('MTU').fontSize(14).fontColor($r('app.color.primary_text')).width(90)
            TextInput({ text: this.mtu }).height(38).layoutWeight(1).type(InputType.Number)
              .onChange((value: string) => {
                this.mtu = value;
              })
          }.width('100%')
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.card'))
        .borderRadius(16)

        Column({ space: 8 }) {
          Text('DNS 与端口').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.primary_text')).width('100%')
          Row() {
            Text('DNS 服务器').fontSize(14).fontColor($r('app.color.primary_text')).width(90)
            TextInput({ text: this.dnsServer }).height(38).layoutWeight(1)
              .onChange((value: string) => {
                this.dnsServer = value;
              })
          }.width('100%')
          Row() {
            Text('混合端口').fontSize(14).fontColor($r('app.color.primary_text')).width(90)
            TextInput({ text: this.mixedPort }).height(38).layoutWeight(1).type(InputType.Number)
              .onChange((value: string) => {
                this.mixedPort = value;
              })
          }.width('100%')
          Button('保存并下发到内核')
            .height(38).fontSize(13).width('100%')
            .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
            .onClick(() => {
              this.save();
              this.patchGeneral();
            })
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.card'))
        .borderRadius(16)

        Column({ space: 8 }) {
          Text('外观与语言').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.primary_text')).width('100%')
          Row({ space: 8 }) {
            ForEach(['system', 'light', 'dark'], (mode: string) => {
              Text(mode === 'system' ? '跟随系统' : (mode === 'light' ? '浅色' : '深色'))
                .fontSize(12)
                .fontColor(this.themeMode === mode ? $r('app.color.on_accent') : $r('app.color.primary_text'))
                .backgroundColor(this.themeMode === mode ? $r('app.color.accent') : $r('app.color.surface_secondary'))
                .padding({ left: 12, right: 12, top: 6, bottom: 6 }).borderRadius(14)
                .onClick(() => {
                  this.chooseTheme(mode);
                })
            }, (mode: string) => mode)
          }.width('100%')
          Row({ space: 8 }) {
            ForEach(['zh_CN', 'en_US'], (lang: string) => {
              Text(lang === 'zh_CN' ? '简体中文' : 'English')
                .fontSize(12)
                .fontColor(this.language === lang ? $r('app.color.on_accent') : $r('app.color.primary_text'))
                .backgroundColor(this.language === lang ? $r('app.color.accent') : $r('app.color.surface_secondary'))
                .padding({ left: 12, right: 12, top: 6, bottom: 6 }).borderRadius(14)
                .onClick(() => {
                  this.chooseLanguage(lang);
                })
            }, (lang: string) => lang)
          }.width('100%')
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.card'))
        .borderRadius(16)

        Column({ space: 6 }) {
          Text('关于').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.primary_text')).width('100%')
          Row() {
            Text('应用版本').fontSize(13).fontColor($r('app.color.secondary_text'))
            Blank()
            Text('0.9.7 (9070000)').fontSize(13).fontColor($r('app.color.primary_text'))
          }.width('100%')
          Row() {
            Text('核心').fontSize(13).fontColor($r('app.color.secondary_text'))
            Blank()
            Text('Concord @ 75f4014').fontSize(13).fontColor($r('app.color.primary_text'))
          }.width('100%')
          Row() {
            Text('原项目').fontSize(13).fontColor($r('app.color.secondary_text'))
            Blank()
            Text('concord-net/FlClash · GPL-3.0').fontSize(13).fontColor($r('app.color.primary_text'))
          }.width('100%')
          if (this.message !== '') {
            Text(this.message).fontSize(12).fontColor($r('app.color.accent')).width('100%')
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.card'))
        .borderRadius(16)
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
