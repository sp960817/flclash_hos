简体中文 | [English](README.en.md)

# FlClash for HarmonyOS NEXT

基于 ArkTS/ArkUI 原生移植的 [FlClash v0.9.8-pre.1+2](https://github.com/concord-net/FlClash)，面向 **HarmonyOS NEXT（API 26、Stage 模型、手机）**，由 [Concord](https://github.com/concord-net/concord) 内核驱动（Rust，固定提交 `c6d556a108df6e2127832515b945c9c2cc086fa1` —— 与 FlClash v0.9.8-pre.1+2 固定的提交完全一致）。

```
app (bundle com.flclash.harmony)
 ├─ ArkTS/ArkUI pages ── AppStore ── ConcordCore ── JsonRpc (unix socket, JSON-RPC 2.0)
 │                                                        │
 └─ FlClashVpnExtension (VpnExtensionAbility, type vpn) ──┤
      ├─ libconcordbridge.so (NAPI): startCore / listenStart / adoptFd / setProtectCallback
      ├─ libconcord.so  (concord-ohos, Rust cdylib, aarch64-unknown-linux-ohos)
      └─ vpnExtension.createVpnConnection → TUN fd → concord_adopt_fd
```

## 锁屏后的 VPN 排查

在 **工具 → 常规 → VPN 与后台运行 → VPN 运行诊断 → 刷新记录** 查看最近的扩展会话、TUN 收包与错误、网络切换和可选定位任务事件。遇到断流请先保留记录，再重启 VPN。参见[诊断判读、系统设置与过夜对照步骤](docs/VPN-LOCKSCREEN.md)。

## 仓库结构

| 路径 | 说明 |
| --- | --- |
| `AppScope/` | 应用级清单（`app.json5`：`com.flclash.harmony`，FlClash 0.9.8-pre.1+2）+ 图标/名称 |
| `entry/src/main/module.json5` | EntryAbility + `FlClashVpnExtension`（类型 `vpn`）+ 权限（`INTERNET`、`GET_NETWORK_INFO`、`KEEP_BACKGROUND_RUNNING`、`CAMERA`、`GET_BUNDLE_INFO`；不需要 `MANAGE_VPN` —— `vpnExtension` API 无需该权限） |
| `entry/src/main/ets/pages/Index.ets` | `@Entry` 页面，承载 `components/Shell.ets`：4 个底部标签页（仪表盘、代理、配置、工具）+ 更多面板 + 子页面栈（`pages/SubPages.ets` 路由清单） |
| `entry/src/main/ets/components/` | Shell、各标签页视图、子页面（`profiles/`、`proxies/`、`requests/`、`dashboard/`、`settings/`、`mitm/`、`mesh/`、`tools/`、`editor/`、`customprofile/`、`access/`、`usage/`）以及通用 UI 组件库（`common/`） |
| `entry/src/main/ets/services/` | `JsonRpc`（concord-ipc/1 握手 + LocalSocket / TCP 回退上的分帧 JSON-RPC 2.0）、`ConcordCore`（RPC API 接口层）、`AppStore`（响应式状态存储 + 持久化）、`VpnManager`（启停 VPN 扩展）、`Models` |
| `entry/src/main/ets/vpnextension/VpnExtension.ets` | `VpnExtensionAbility`：创建 TUN（172.19.0.1/30 + fdfe:dcba:9876::1/126，默认路由 `0.0.0.0/0` + `::/0`、DNS、MTU），保护进程网络，将 fd 交给 concord，并在 `onDestroy` 中清理 |
| `entry/src/main/cpp/` | NAPI 桥接 `napi_init.cpp`（以及供 IDE 构建用的 `CMakeLists.txt`、`types/libconcordbridge/Index.d.ts`） |
| `scripts/build-concord-ohos.sh` | 将固定提交的 concord 克隆到 `core/concord`（已 gitignore），安装 Rust 1.100.0 + `aarch64-unknown-linux-ohos`，使用 OHOS NDK clang 构建 `concord-ohos`，把真实的 `libconcord.so`（ARM64 ELF）复制到 `entry/libs/arm64-v8a/` —— 见下方验证说明 |
| `scripts/build-native-bridge.sh` | 使用 NDK clang++ 编译 `libconcordbridge.so`（存在 `libconcord.so` 时链接它，否则进行 stub 构建） |
| `scripts/build-hap.sh` | bridge → hvigorw assembleHap → 输出 HAP 路径 |
| `docs/ARCHITECTURE.md` | 架构、协议、VPN 交接、已知缺口 |
| `docs/core-build-status.md` | Concord core 构建的具体命令与结果 |

## 构建

前置条件（本机已就绪）：DevEco Studio 26.0.0 + HarmonyOS SDK API 26（`~/Library/Huawei/CommandLineTools/26.0.1`），并可访问 GitHub / crates.io。编译无需设备或模拟器。

```bash
# 1. Rust 内核（从 concord @ c6d556a 构建的真实 libconcord.so；热缓存下约 3 分钟）
bash scripts/build-concord-ohos.sh          # → entry/libs/arm64-v8a/libconcord.so (ARM64 ELF)
#    若曾脱离脚本环境直接运行 `cargo build`，aws-lc-sys 会缓存空归档：
#    cargo clean -p aws-lc-sys --release --target aarch64-unknown-linux-ohos  （之后重新运行脚本）

# 2. NAPI 桥接 + HAP
bash scripts/build-hap.sh
# 等价的手动步骤：
bash scripts/build-native-bridge.sh
export DEVECO_DIR=/Applications/DevEco-Studio.app/Contents
export DEVECO_SDK_HOME="$DEVECO_DIR/sdk" JAVA_HOME="$DEVECO_DIR/jbr/Contents/Home"
export PATH="$DEVECO_DIR/tools/node/bin:$DEVECO_DIR/tools/ohpm/bin:$PATH"
ohpm install
"$DEVECO_DIR/tools/hvigor/bin/hvigorw" assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
# → entry/build/default/outputs/default/entry-default-unsigned.hap
```

安装到已签名设备（需要在 `build-profile.json5` 中配置签名，该文件不提交）：

```bash
hdc install entry/build/default/outputs/default/entry-default-signed.hap
```

## v0.9.8-pre.1+2 移植范围

[上游预发布版](https://github.com/concord-net/FlClash/releases/tag/v0.9.8-pre.1%2B2) 的 HarmonyOS 实现使用 Flutter。本项目保留 ArkTS/ArkUI 和单内核 VPN 扩展。配置预览、解密和订阅转换在本地 Rust 工作线程运行。工具页新增规则与 DNS 查询，自定义配置支持按出口编辑 DNS，代理卡片显示不可用原因，宽屏用量表支持排序。详见[迁移记录和未覆盖项](docs/MIGRATION-0.9.8.md)。

- **外壳 / 主题 / i18n** — 4 个底部标签页（仪表盘、代理、配置、工具）+ 更多面板（请求、资源、日志、用量）+ 子页面栈；7 种语言（en/es/fr/ja/ko/ru/zh，每种 1 566 个 key）；浅色/深色/跟随系统模式、种子色配色、颜色风格、文字缩放、字体、填充式前缀图标、Liquid Glass 提示；首次启动免责声明门禁。
- **内核协议** — `concord-ipc/1` HMAC-SHA256 握手 + `u32le` 帧，LocalSocket 上的 JSON-RPC 2.0，`$/event` + `$/credit` + `$/cancel` + resync 流，`error.data.kind`；单内核会话（VPN 扩展持有内核，UI 通过 `concord-session.json` 连接其监听器）。
- **配置** — URL/文件/二维码/剪贴板/自定义构建器导入、订阅 userinfo、自动更新定时器、编辑/预览/检查/校验、Recipe 应用（`config.apply source.whole`：override + script + providers + patch）、age 加密配置（`concord-config`）、导出、trustInbounds、图标集、脚本库、资源中心（geo 更新、`convert.*`、`ruleSet.*`、provider side-load）。
- **代理** — 分组标签页/列表视图、选择、`delay.test` 批量队列、provider 组（`provider.*`）、定义面板、分组展开、分组图标（见下文）。
- **请求 / 连接 / 日志 / 用量** — 连接 watch 运行日志与 facets、条件过滤（AND/OR）与保存预设、详情面板、关闭单个/全部；HTTP 片段（`mitm.query/exchange/body`）、DNS 片段（`dns.watch`/`dns.query`）、内存详情（`core.stats {view:"detail"}`）；带级别筛选和复制的日志流；用量页面（日/周/月，本地存储）通过 `usage.take/ack/stop`。
- **仪表盘** — 13 个小组件（经典/bloom 状态卡、流量、出站模式、配置、代理组、连接统计、内网 IP、内存、今日用量、服务状态、配置警告、tailnet、MITM）、小组件编辑器/槽位、IP 质量面板（`probe.outboundIp`、`probe.services`）。
- **MITM** — 全部 `mitm.*` RPC：证书查看/生成/签发、hosts、模块（列表/状态/读取/拉取）、校验、交换查看器。
- **Mesh / Tailscale** — 设置、`mesh.status/watch`、登录/登出、设备、出口节点、ping、`tailscaleInbound`。
- **设置** — 通用、TUN、DNS/sniffer/NTP/TUN/general 覆写（Recipe patch）、Hosts、User agents、端口、按需页面；对固定版本接受的字段使用 `config.patch`。
- **工具** — 访问控制（通过 `VpnConfig.trustedApplications`/`blockedApplications` 实现分应用 VPN）、备份与恢复（zip + WebDAV）、主题页面、关于、免责声明、开发者、检查更新。

### 验证范围

使用项目脚本构建内核和未签名 HAP，运行 `node tools/pin_check.mjs` 核对 RPC 名称。安装前请自行签名。旧版[计划](docs/PARITY-PLAN.md)和[审计](docs/PARITY-REPORT.md)中的真机记录及统计仅适用于 v0.9.7。此预发布版未做真机验证。

## 许可

本项目是 [FlClash](https://github.com/concord-net/FlClash)（GPL-3.0）的 HarmonyOS NEXT 非官方第三方移植，基于 [Concord](https://github.com/concord-net/concord) 核心（GPL-3.0，pin `c6d556a`）。本项目与 FlClash、Concord 官方项目无关联，也未获其官方背书；原作品的版权归原作者所有。

本仓库的所有修改同样以 GPL-3.0 发布。完整许可证文本见 [LICENSE](LICENSE)。

## 致谢与出处

- [FlClash](https://github.com/concord-net/FlClash) —— 本 HarmonyOS NEXT 移植所基于的原项目。
- [Concord](https://github.com/concord-net/concord) —— 驱动本应用的 Rust 核心（pin `c6d556a108df6e2127832515b945c9c2cc086fa1`）。
- 感谢所有上游作者与贡献者；原版权归其所有。
