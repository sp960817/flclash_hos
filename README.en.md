[简体中文](README.md) | English

# FlClash for HarmonyOS NEXT

ArkTS/ArkUI native port of [FlClash v0.9.8-pre.1+2](https://github.com/concord-net/FlClash) for **HarmonyOS NEXT (API 26, Stage model, phone)**, powered by the [Concord](https://github.com/concord-net/concord) core (Rust, pinned at `c6d556a108df6e2127832515b945c9c2cc086fa1` — the exact commit FlClash v0.9.8-pre.1+2 pins).

```
app (bundle com.flclash.harmony)
 ├─ ArkTS/ArkUI pages ── AppStore ── ConcordCore ── JsonRpc (unix socket, JSON-RPC 2.0)
 │                                                        │
 └─ FlClashVpnExtension (VpnExtensionAbility, type vpn) ──┤
      ├─ libconcordbridge.so (NAPI): startCore / listenStart / adoptFd / setProtectCallback
      ├─ libconcord.so  (concord-ohos, Rust cdylib, aarch64-unknown-linux-ohos)
      └─ vpnExtension.createVpnConnection → TUN fd → concord_adopt_fd
```

## Repository layout

| Path | What |
| --- | --- |
| `AppScope/` | App-level manifest (`app.json5`: `com.flclash.harmony`, FlClash 0.9.8-pre.1+2) + icon/name |
| `entry/src/main/module.json5` | EntryAbility + `FlClashVpnExtension` (type `vpn`) + permissions (`INTERNET`, `GET_NETWORK_INFO`, `KEEP_BACKGROUND_RUNNING`, `CAMERA`, `GET_BUNDLE_INFO`; no `MANAGE_VPN` — the `vpnExtension` APIs require none) |
| `entry/src/main/ets/pages/Index.ets` | `@Entry` page hosting `components/Shell.ets`: 4 bottom tabs (Dashboard, Proxies, Profiles, Tools) + More sheet + sub-page stack (`pages/SubPages.ets` route manifest) |
| `entry/src/main/ets/components/` | Shell, tab views, sub-pages (`profiles/`, `proxies/`, `requests/`, `dashboard/`, `settings/`, `mitm/`, `mesh/`, `tools/`, `editor/`, `customprofile/`, `access/`, `usage/`) and the common UI kit (`common/`) |
| `entry/src/main/ets/services/` | `JsonRpc` (concord-ipc/1 handshake + framed JSON-RPC 2.0 over LocalSocket / TCP fallback), `ConcordCore` (RPC API surface), `AppStore` (reactive store + persistence), `VpnManager` (start/stop the VPN extension), `Models` |
| `entry/src/main/ets/vpnextension/VpnExtension.ets` | `VpnExtensionAbility`: creates TUN (172.19.0.1/30 + fdfe:dcba:9876::1/126, default routes `0.0.0.0/0` + `::/0`, DNS, MTU), protects the process net, hands the fd to concord, tears down in `onDestroy` |
| `entry/src/main/cpp/` | NAPI bridge `napi_init.cpp` (+ `CMakeLists.txt` for IDE builds, `types/libconcordbridge/Index.d.ts`) |
| `scripts/build-concord-ohos.sh` | Clones concord at the pinned commit into `core/concord` (gitignored), installs Rust 1.100.0 + `aarch64-unknown-linux-ohos`, builds `concord-ohos` with the OHOS NDK clang, copies the real `libconcord.so` (ARM64 ELF) to `entry/libs/arm64-v8a/` — see verification below |
| `scripts/build-native-bridge.sh` | Compiles `libconcordbridge.so` with the NDK clang++ (links `libconcord.so` when present, else stub build) |
| `scripts/build-hap.sh` | bridge → hvigorw assembleHap → prints HAP path |
| `docs/ARCHITECTURE.md` | Architecture, protocol, VPN hand-off, known gaps |
| `docs/core-build-status.md` | Exact commands + result of the Concord core build |

## Build

Prerequisites (already on this Mac): DevEco Studio 26.0.0 + HarmonyOS SDK API 26 (`~/Library/Huawei/CommandLineTools/26.0.1`), network access to GitHub/crates.io. No device or emulator is required to compile.

```bash
# 1. Rust core (real libconcord.so built from concord @ c6d556a; ~3 min warm)
bash scripts/build-concord-ohos.sh          # → entry/libs/arm64-v8a/libconcord.so (ARM64 ELF)
#    If a bare `cargo build` ever ran without the script's env, aws-lc-sys caches an empty archive:
#    cargo clean -p aws-lc-sys --release --target aarch64-unknown-linux-ohos  (then re-run the script)

# 2. NAPI bridge + HAP
bash scripts/build-hap.sh
# equivalent manual steps:
bash scripts/build-native-bridge.sh
export DEVECO_DIR=/Applications/DevEco-Studio.app/Contents
export DEVECO_SDK_HOME="$DEVECO_DIR/sdk" JAVA_HOME="$DEVECO_DIR/jbr/Contents/Home"
export PATH="$DEVECO_DIR/tools/node/bin:$DEVECO_DIR/tools/ohpm/bin:$PATH"
ohpm install
"$DEVECO_DIR/tools/hvigor/bin/hvigorw" assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
# → entry/build/default/outputs/default/entry-default-unsigned.hap
```

Install on a signed device (requires a signing config in `build-profile.json5`, not committed):

```bash
hdc install entry/build/default/outputs/default/entry-default-signed.hap
```


## v0.9.8-pre.1+2 port

The [upstream prerelease](https://github.com/concord-net/FlClash/releases/tag/v0.9.8-pre.1%2B2) includes a Flutter OHOS client. This port keeps ArkUI and one VPN-owned engine. Native workers handle profile preview, decryption and conversion. Tools adds rule and DNS lookup. The custom editor supports DNS exits, proxy cards explain unavailable nodes, and the wide usage table supports sorting. See [migration notes and remaining gaps](docs/MIGRATION-0.9.8.md).

- **Shell / theme / i18n** — 4 bottom tabs (Dashboard, Proxies, Profiles, Tools) + More sheet (Requests, Resources, Logs, Usage) + sub-page stack; 7 locales (en/es/fr/ja/ko/ru/zh, 1 566 keys each); light/dark/system mode, seed-colour palette, color style, text scale, font family, filled prefix icons, Liquid Glass hints; first-run disclaimer gate.
- **Core protocol** — `concord-ipc/1` HMAC-SHA256 handshake + `u32le` frames, JSON-RPC 2.0 over LocalSocket, `$/event` + `$/credit` + `$/cancel` + resync streams, `error.data.kind`; single-core session (the VPN extension owns the core and the UI dials its listener via `concord-session.json`).
- **Profiles** — URL/file/QR/clipboard/custom-builder import, subscription userinfo, auto-update timer, edit/preview/inspect/validate, Recipe apply (`config.apply source.whole`: override + script + providers + patch), age-encrypted profiles (`concord-config`), export, trustInbounds, icon sets, script library, resources hub (geo update, `convert.*`, `ruleSet.*`, provider side-load).
- **Proxies** — group tabs / list views, select, `delay.test` queue, provider groups (`provider.*`), definition sheet, group unfold, group icons (see below).
- **Requests / connections / logs / usage** — connection watch run log with facets, condition filters (AND/OR) and saved presets, detail pane, close one/all; HTTP segment (`mitm.query/exchange/body`), DNS segment (`dns.watch`/`dns.query`), memory detail (`core.stats {view:"detail"}`); log stream with level chips and copy; usage page (day/week/month, local store) via `usage.take/ack/stop`.
- **Dashboard** — 13 widgets (status card classic/bloom, traffic, outbound mode, profiles, proxy groups, connection stats, intranet IP, memory, usage today, service status, config warnings, tailnet, MITM), widget editor/slots, IP-quality sheet (`probe.outboundIp`, `probe.services`).
- **MITM** — all `mitm.*` RPCs: certificate view/generate/issue, hosts, modules (list/status/read/fetch), validation, exchange viewer.
- **Mesh / Tailscale** — settings, `mesh.status/watch`, login/logout, devices, exit node, ping, `tailscaleInbound`.
- **Settings** — General, TUN, DNS/sniffer/NTP/TUN/general overrides (Recipe patch), Hosts, User agents, ports, on-demand page; `config.patch` for the fields the pin accepts.
- **Tools** — access control (per-app VPN via `VpnConfig.trustedApplications`/`blockedApplications`), backup & restore (zip + WebDAV), theme page, about, disclaimer, developer, check-update.

### Verification

Build the core and unsigned HAP with the scripts above, then run `node tools/pin_check.mjs` to check RPC names. Sign the HAP before installation. The [plan](docs/PARITY-PLAN.md) and [audit](docs/PARITY-REPORT.md) record v0.9.7 results only. This prerelease has no device verification.

## License

This project is an unofficial third-party port of [FlClash](https://github.com/concord-net/FlClash) to HarmonyOS NEXT. FlClash is licensed under GPL-3.0. It is built on the [Concord](https://github.com/concord-net/concord) core (GPL-3.0, pinned at `c6d556a`), and is not affiliated with or endorsed by the FlClash or Concord projects; copyright in the original work remains with its respective authors.

All changes in this repository are also released under the GPL-3.0. See [LICENSE](LICENSE) for the full license text.

## Acknowledgments

- [FlClash](https://github.com/concord-net/FlClash) — the original project this HarmonyOS NEXT port is based on.
- [Concord](https://github.com/concord-net/concord) — the Rust core powering the app (pinned at `c6d556a108df6e2127832515b945c9c2cc086fa1`).
- All upstream authors and contributors; original copyright belongs to them.
