[简体中文说明](README.zh-CN.md) | English

# FlClash for HarmonyOS NEXT

ArkTS/ArkUI native port of [FlClash v0.9.7](https://github.com/concord-net/FlClash) for **HarmonyOS NEXT (API 26, Stage model, phone)**, powered by the [Concord](https://github.com/concord-net/concord) core (Rust, pinned at `75f4014f32e149732979cf167485820199263400` — the exact commit FlClash v0.9.7 pins).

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
| `AppScope/` | App-level manifest (`app.json5`: `com.flclash.harmony`, FlClash 0.9.7) + icon/name |
| `entry/src/main/module.json5` | EntryAbility + `FlClashVpnExtension` (type `vpn`) + permissions (`INTERNET`, `GET_NETWORK_INFO`, `KEEP_BACKGROUND_RUNNING`, `CAMERA`, `GET_BUNDLE_INFO`; no `MANAGE_VPN` — the `vpnExtension` APIs require none) |
| `entry/src/main/ets/pages/Index.ets` | `@Entry` page hosting `components/Shell.ets`: 4 bottom tabs (Dashboard, Proxies, Profiles, Tools) + More sheet + sub-page stack (`pages/SubPages.ets` route manifest) |
| `entry/src/main/ets/components/` | Shell, tab views, sub-pages (`profiles/`, `proxies/`, `requests/`, `dashboard/`, `settings/`, `mitm/`, `mesh/`, `tools/`, `editor/`, `customprofile/`, `access/`, `usage/`) and the common UI kit (`common/`) |
| `entry/src/main/ets/services/` | `JsonRpc` (concord-ipc/1 handshake + framed JSON-RPC 2.0 over LocalSocket / TCP fallback), `ConcordCore` (RPC API surface), `AppStore` (reactive store + persistence), `VpnManager` (start/stop the VPN extension), `Models` |
| `entry/src/main/ets/vpnextension/VpnExtension.ets` | `VpnExtensionAbility`: creates TUN (172.19.0.1/30 + fdfe:dcba:9876::1/126, default routes `0.0.0.0/0` + `::/0`, DNS, MTU), protects the process net, hands the fd to concord, tears down in `onDestroy` |
| `entry/src/main/cpp/` | NAPI bridge `napi_init.cpp` (+ `CMakeLists.txt` for IDE builds, `types/libconcordbridge/Index.d.ts`) |
| `scripts/build-concord-ohos.sh` | Clones concord at the pinned commit into `core/concord` (gitignored), installs Rust 1.100.0 + `aarch64-unknown-linux-ohos`, builds `concord-ohos` with the OHOS NDK clang, copies the real `libconcord.so` (32 MB, ARM64 ELF) to `entry/libs/arm64-v8a/` — **verified working** |
| `scripts/build-native-bridge.sh` | Compiles `libconcordbridge.so` with the NDK clang++ (links `libconcord.so` when present, else stub build) |
| `scripts/build-hap.sh` | bridge → hvigorw assembleHap → prints HAP path |
| `docs/ARCHITECTURE.md` | Architecture, protocol, VPN hand-off, known gaps |
| `docs/core-build-status.md` | Exact commands + result of the Concord core build |

## Build

Prerequisites (already on this Mac): DevEco Studio 26.0.0 + HarmonyOS SDK API 26 (`~/Library/Huawei/CommandLineTools/26.0.1`), network access to GitHub/crates.io. No device or emulator is required to compile.

```bash
# 1. Rust core (real libconcord.so built from concord @ 75f4014; ~3 min warm)
bash scripts/build-concord-ohos.sh          # → entry/libs/arm64-v8a/libconcord.so (32 MB ARM64 ELF)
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


## Feature parity vs FlClash v0.9.7

**Status: parity reached at code/compile level.** Of the 115-row feature table in
[`docs/PARITY-PLAN.md`](docs/PARITY-PLAN.md) (5 rows are desktop/Android-only N/A), **110 non-N/A rows: 103 IMPLEMENTED,
7 SIMPLIFIED, 0 MISSING, 0 WRONG**. Per-row verdicts with file:symbol evidence, the defect list and the audit rounds live in
[`docs/PARITY-REPORT.md`](docs/PARITY-REPORT.md) (Round 1 on `ea688d0`, Round 2 re-audit on `869d628`, Round 3 note on T4/FIX-E).

Implemented in the port (all rewritten in ArkTS/ArkUI, no Flutter):
- **Shell / theme / i18n** — 4 bottom tabs (Dashboard, Proxies, Profiles, Tools) + More sheet (Requests, Resources, Logs, Usage) + sub-page stack; 7 locales (en/es/fr/ja/ko/ru/zh, 1 566 keys each); light/dark/system mode, seed-colour palette, color style, text scale, font family, filled prefix icons, Liquid Glass hints; first-run disclaimer gate.
- **Core protocol** — `concord-ipc/1` HMAC-SHA256 handshake + `u32le` frames, JSON-RPC 2.0 over LocalSocket, `$/event` + `$/credit` + `$/cancel` + resync streams, `error.data.kind`; single-core session (the VPN extension owns the core and the UI dials its listener via `concord-session.json`).
- **Profiles** — URL/file/QR/clipboard/custom-builder import, subscription userinfo, auto-update timer, edit/preview/inspect/validate, Recipe apply (`config.apply source.compose`: override + script + providers + patch), age-encrypted profiles (`config.decrypt`), export, trustInbounds, icon sets, script library, resources hub (geo update, `convert.*`, `ruleSet.*`, provider side-load).
- **Proxies** — group tabs / list views, select, `delay.test` + `delay.run` stream, provider groups (`provider.*`), definition sheet, group unfold, group icons (see below).
- **Requests / connections / logs / usage** — connection watch run log with facets, condition filters (AND/OR) and saved presets, detail pane, close one/all; HTTP segment (`mitm.query/exchange/body`), DNS segment (`dns.watch`/`dns.query`), memory detail (`core.stats {view:"detail"}`); log stream with level chips and copy; usage page (day/week/month, local store) via `usage.take/ack/stop`.
- **Dashboard** — 13 widgets (status card classic/bloom, traffic, outbound mode, profiles, proxy groups, connection stats, intranet IP, memory, usage today, service status, config warnings, tailnet, MITM), widget editor/slots, IP-quality sheet (`probe.outboundIp`, `probe.services`).
- **MITM** — all `mitm.*` RPCs: certificate view/generate/issue, hosts, modules (list/status/read/fetch), validation, exchange viewer.
- **Mesh / Tailscale** — settings, `mesh.status/watch`, login/logout, devices, exit node, ping, `tailscaleInbound`.
- **Settings** — General, TUN, DNS/sniffer/NTP/TUN/general overrides (Recipe patch), Hosts, User agents, ports, on-demand page; `config.patch` for the fields the pin accepts.
- **Tools** — access control (per-app VPN via `VpnConfig.trustedApplications`/`blockedApplications`), backup & restore (zip + WebDAV), theme page, about, disclaimer, developer, check-update.

### The 7 simplified rows (see `docs/PARITY-REPORT.md`)

- **P8 release memory / pressure / crash** — `core.releaseMemory` and `debug.crash` are wired; `core.setPressure` exists only as a wrapper because HarmonyOS offers no public per-app memory-pressure callback.
- **D4 current outbound exit display** — exit IP, country flag (emoji), chain and delay are shown; FlClash's animated exit-flag globe / backdrop art is not reproduced.
- **F13 / T10 YAML & script editor** — line numbers, undo/redo, find/replace, a read-only syntax-highlighted preview (`services/EditorSyntax.ets`), `config.validate` on a temp file for YAML and `JSON.parse` for JSON; no in-place highlighting while typing, no completion popup, no tree-sitter.
- **S9 On-demand** — local-only toggle (`VpnExtensionAbility` has no on-demand trigger).
- **S11 Access control** — per-app VPN works; the installed-app list is permission-gated on HarmonyOS NEXT (`ohos.permission.ENTERPRISE_GET_INSTALLED_BUNDLE_LIST`, ACL), so apps are entered by bundle name (labels resolved via `GET_BUNDLE_INFO`), without app icons.
- **S22 App icon / splash / launcher shortcuts** — the FlClash v0.9.7 icon is redrawn as a 1024² PNG; no launcher shortcuts.
- **T4 icon-set picker** — icon sets are added/synced on-device and applied to group display (URL, `data:`, `name:`/`set:`/`@set/icon` references, bundled `ic_*` media, emoji, monogram fallback) in the Proxies list/tab headers and the dashboard ProxyGroups card; the custom-profile builder has no group-icon picker yet (a group shows whatever `icon:` its profile carries).

### Verification caveat

- **Build / static checks**: `bash scripts/build-hap.sh` → BUILD SUCCESSFUL (HAP `entry/build/default/outputs/default/entry-default-unsigned.hap`, ~40 MB, **unsigned** — sign it in DevEco with your Huawei account to install); `node tools/protocol_check.mjs` (43), `tools/proxy_check.mjs` (16), `tools/ws5_requests_check.mjs` (56), `tools/editor_syntax_check.mjs` (62) all pass; RPC shapes were sampled against the concord pin schema `75f4014`.
- **Device-verified on ACO-AL00 (API 26)** with a signed HAP: install / cold launch, first-run disclaimer gate, tabs and Tools pages smoke, connect → UI auto-attaches to the VPN extension core (session → TUN → `tun.start` → `engine.start`), stop → session/socket cleared and extension exits, repeat. Details in [`docs/PARITY-REPORT.md`](docs/PARITY-REPORT.md) — "Device verification (2026-12-28)".
- **Still NOT verified at runtime**: a real subscription profile — `config.apply` compose and actual traffic (no profile is stored on the device); ScanKit, file pickers, clipboard, WebDAV and per-app VPN remain compile-only. HarmonyOS allows one VPN at a time: turn off any other VPN app (e.g. MeshRoute) before connecting, otherwise `conn.create()` fails with "tunnel start failed: unknown error".

## License

This project is an unofficial third-party port of [FlClash](https://github.com/concord-net/FlClash) to HarmonyOS NEXT. FlClash is licensed under GPL-3.0. It is built on the [Concord](https://github.com/concord-net/concord) core (GPL-3.0, pinned at `75f4014`), and is not affiliated with or endorsed by the FlClash or Concord projects; copyright in the original work remains with its respective authors.

All changes in this repository are also released under the GPL-3.0. See [LICENSE](LICENSE) for the full license text.

## Acknowledgments

- [FlClash](https://github.com/concord-net/FlClash) — the original project this HarmonyOS NEXT port is based on.
- [Concord](https://github.com/concord-net/concord) — the Rust core powering the app (pinned at `75f4014f32e149732979cf167485820199263400`).
- All upstream authors and contributors; original copyright belongs to them.
