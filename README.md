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
| `entry/src/main/module.json5` | EntryAbility + `FlClashVpnExtension` (type `vpn`) + permissions (`INTERNET`, `MANAGE_VPN`, `GET_NETWORK_INFO`, `KEEP_BACKGROUND_RUNNING`) |
| `entry/src/main/ets/pages/Index.ets` | Shell with FlClash's 7 sections: 概览 / 代理 / 配置 / 规则 / 连接 / 日志 / 设置 |
| `entry/src/main/ets/components/*.ets` | One view per section (see parity matrix) |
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

### Implemented in this port

| Area | FlClash v0.9.7 | HarmonyOS port |
| --- | --- | --- |
| Dashboard (概览) | status, traffic chart, current profile/node, quick actions | ✅ status card, connect/disconnect via VPN extension, live traffic up/down + history bars, current profile/node/delay, stats, core bridge version |
| Proxies (代理) | group tabs, node list, latency, select, delay test | ⚠️ group chips, node list, selected marker, `proxy.select` ok; `delay.test` called per node but result is parsed from `delay`/`ms` while core returns `{name,url,value}` → latency always shows failed |
| Profiles (配置) | import URL/file, select/apply, update subscription, delete | ✅ import from URL (http) or pasted content, select & apply (`config.apply` ⚠️ sends `{source:{kind:{file}}}`; core expects `{source:{whole:{path,selection,options,host,tailscaleInbound}}}` → rejected), re-update (re-download/rewrite), delete; persisted in `filesDir/profiles.json` |
| Rules (规则) | list + search | ✅ `rule.list`, search over type/payload/proxy |
| Connections (连接) | live list, close one/all | ⚠️ live upsert via `connection.watch` notifications ok; `connection.close` sends `{id}` but core expects `{ids:[u64]}` or `{all:true}` |
| Logs (日志) | streaming log view + level filter | ✅ `log.watch` stream, level chips, clear |
| Settings (设置) | TUN, DNS, port, theme, language, about, engine/DNS actions | ⚠️ TUN/IPv6/address/MTU stored locally; `config.patch` sends `{tun:{enabled,mtu},dns:{...}}` but core `ConfigPatchParams` has `tun:{enable}`, `mixedPort`, `ipv6`… no `enabled`/`mtu`/`dns` → rejected; engine start/stop, clear DNS cache, theme/language selection, about |
| VPN | TUN + protect | ✅ `VpnExtensionAbility`: TUN create, default routes v4/v6, `protectProcessNet()` + protect callback, `concord_adopt_fd`; ⚠️ adopted handle is never passed to the core via `tun.start` `{source:{kind:"inherited",handle}}` → fd not attached |
| Core protocol | JSON-RPC 2.0 to Concord | ✅ full `concord-ipc/1` HMAC-SHA256 handshake + `u32le`-framed JSON-RPC over LocalSocket, TCP fallback, notification dispatch |

### Not ported yet (known gaps vs FlClash v0.9.7)

- No Flutter UI — all screens are rewritten in ArkUI from the FlClash flows, so layout details differ.
- Not implemented: MITM (module editor, certificates, exchange viewer), Mesh/Tailscale login & status, IP quality probes, rule-set inspection/geo update UI, provider side-load UI, override/script editor (rule/form editors), hotkeys/tray/desktop-only features, QR scan import, per-app VPN split (`trustedApplications`/`blockedApplications`), subscription auto-update scheduling, multi-profile override scripts.
- RPC parameter shapes were checked statically against concord @ 75f4014 proto types (`crates/proto/src/types/*.rs`) and FlClash v0.9.7 `rpc_core_api.dart` (no device to run them): `config.apply`, `connection.close`, `delay.test` result and `config.patch` do NOT match the core schema, and `tun.start` is never called (see rows above, file:line in review). `concord-ipc/1` handshake + `u32le` framing DO match `crates/ipc/src/auth.rs`. `proxy.watch` / `connection.watch` / `log.watch` / `traffic.watch` snapshot+delta parsers are tolerant (accept `{proxies:[...]}`, bare arrays, string rules, etc.).
- `/opt`-style settings from FlClash's general config are only partially mapped (tun, dns, port, mtu).
- UI is Chinese-first with English resource stubs; theme selection is stored but the app uses the light system palette.
- **Core build**: `libconcord.so` builds and is linked into the HAP (real `concord-ohos` cdylib, exports `concord_start` / `concord_set_platform_host` / `concord_listen` / `concord_listen_stop` / `concord_adopt_fd`). See `docs/core-build-status.md`.
- **Untested on device**: no HarmonyOS device/emulator was attached (`hdc list targets` empty). VPN extension, NAPI bridge, local socket session and the core itself are compile-verified only.
- Architecture note: UI process and VPN extension process each start an in-process core today; production wiring should let the UI dial the extension's listener (`ConcordCore.connectExternal(path, token)` already exists for that).

## License

GPL-3.0-or-later, matching upstream FlClash.
