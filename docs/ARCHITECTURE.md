# Architecture — FlClash for HarmonyOS NEXT

## 1. Stack

| Layer | Choice |
| --- | --- |
| UI | ArkTS / ArkUI (Stage model, API 26, phone), one `@Entry` page with 7 section views |
| State | `AppStore` singleton (observer pattern via `subscribe()`), persisted to `filesDir/{settings,profiles}.json` |
| Core client | `JsonRpc` — JSON-RPC 2.0 over HarmonyOS `LocalSocket` (unix domain socket) with a `TCPSocket` fallback |
| Core | Concord `concord-ohos` cdylib → `libconcord.so` (Rust, `aarch64-unknown-linux-ohos`, pin `75f4014f32e149732979cf167485820199263400`) |
| Bridge | `libconcordbridge.so` — NAPI module (`napi_init.cpp`) wrapping the C ABI of `bins/ohos` + `crates/ffi` |
| VPN | `FlClashVpnExtension` (`VpnExtensionAbility`, type `vpn`) using `@ohos.net.vpnExtension` |

## 2. Processes and data flow

```
EntryAbility (UI process)                       FlClashVpnExtension (extension process)
  AppStore.init(filesDir)                         store.init(filesDir)
  └─ ConcordCore.startLocal(filesDir)             └─ ConcordCore.startLocal(filesDir)
       native.startCore()  ── concord_start()          (same, in-process core)
       native.listenStart(path, token)  ── concord_listen()
       JsonRpc.connectUnix(path, token) ── HMAC handshake (concord-ipc/1)
       core.hello {protocol:{min:1,max:1}, client:{name,version}}
       core.init {home, sdkInt:26}
       engine.start / config.apply / proxy.watch ...    vpnExtension.createVpnConnection(ctx)
                                                         conn.create(VpnConfig) -> TUN fd
                                                         conn.protectProcessNet()   (API 22+)
                                                         native.setProtectCallback(cb) -> concord_set_platform_host
                                                         native.adoptFd(fd) -> concord_adopt_fd
                                                         store.applyProfile(selected) / engine.start
```

Both processes can run a core; the extension owns the TUN. `ConcordCore.connectExternal(path, token)`
exists for the production wiring where the UI dials only the extension's listener (not enabled by
default because the extension's `filesDir`/socket path/token provisioning is untested on device).

## 3. Concord IPC protocol (implemented in `services/JsonRpc.ets`)

From `crates/ipc/src/auth.rs`, `crates/ipc/src/frame.rs`, `crates/ffi/src/listen.rs`:

1. Client → core: `u32le(16)` + 16-byte random nonce (`initiator`).
2. Core → client: `u32le(48)` + 16-byte `responder` nonce + 32-byte proof
   `HMAC-SHA256(key = token_ascii, "concord-ipc/1" ‖ 0x02 ‖ initiator ‖ responder)`.
3. Client verifies (constant time), replies `u32le(32)` +
   `HMAC-SHA256(token, "concord-ipc/1" ‖ 0x01 ‖ initiator ‖ responder)`.
4. Frames: `u32le(len)` + UTF-8 JSON. Requests `{jsonrpc:"2.0", id, method, params}`;
   responses `{jsonrpc:"2.0", id, result|error:{code,message}}`; notifications `{jsonrpc:"2.0", method, params}`.

`token` must be exactly 32 lowercase hex digits (`Token::parse`), generated with
`cryptoFramework.createRandom().generateRandomSync(16)`.
HMAC is computed with `@ohos.security.cryptoFramework` (`SymKeyGenerator('HMAC').convertKey`,
`Mac('SHA256')`). Frames are processed sequentially through a promise chain so the async HMAC
verification stays ordered.

## 4. RPC methods called (FlClash v0.9.7 names, `lib/core/api/rpc_core_api.dart` + Concord `schema/api.json`)

Session order per concord `.agents/embedding.md`: `core.hello` (protocol range 1..1 + client info) →
`core.init` → `config.apply` → `engine.start`; streams via `*.watch`.
Only the extension's core should apply configs (two cores over one home would fight over MITM files).

`core.init`, `core.capabilities`, `core.stats`, `engine.start`, `engine.stop`, `engine.state`,
`config.general`, `config.apply`, `config.patch`, `config.decrypt`, `profile.preview`,
`profile.clearEffect`, `proxy.watch`, `proxy.select`, `proxy.definition`, `delay.test`,
`rule.list`, `connection.watch`, `connection.close`, `log.watch`, `traffic.watch`,
`dns.clearCache`, `network.reset`, `geo.update`, `provider.list`, `provider.update`,
`convert.decodeLinks`.

Notifications handled: `*traffic*` → `TrafficSample`; `*log*` → `LogItem`; `*connection*` →
snapshot `{snapshot:{connections:[...]}}` or delta upsert/close; `*proxy*` → snapshot
`{snapshot:{proxies:[...]}}` or `{group,name,now}` delta.

## 5. NAPI bridge (`entry/src/main/cpp/napi_init.cpp`)

Exports (module name `concordbridge`, file `libconcordbridge.so`):

| JS name | Concord symbol | Notes |
| --- | --- | --- |
| `startCore()` | `concord_start()` | 0 = running; idempotent |
| `listenStart(path, token)` | `concord_listen(path, token)` | needs the `listen` feature, enabled for `target_env = "ohos"` in `bins/ohos/Cargo.toml` |
| `listenStop()` | `concord_listen_stop()` | |
| `adoptFd(fd)` | `concord_adopt_fd(fd)` | returns session id as string ("" on failure) |
| `setProtectCallback(cb)` | `concord_set_platform_host(&host)` | `cb(fd)` runs on the JS thread through a `napi_threadsafe_function`; the core worker blocks in `CHost::protect` (`block_in_place`) until `cb` returns |
| `clearProtectCallback()` | `concord_set_platform_host(NULL)` | |
| `bridgeVersion()`, `lastError()` | — | diagnostics |

When `entry/libs/arm64-v8a/libconcord.so` is absent the script compiles the bridge **without**
`FLCLASH_HAVE_CONCORD`, and every function behaves as "core unavailable" (`startCore` → -1,
`lastError` explains). The app then builds and renders in the "core not connected" state.

Why two `.so` files: `bins/ohos` sets `-Wl,-soname,libconcord.so` for the core, while an ArkTS
NAPI import needs a file named after its module (`libconcordbridge.so`). The bridge links
`-lconcord` from the same directory, so the loader resolves it next to the bridge inside the HAP.

## 6. VPN extension (`vpnextension/VpnExtension.ets`)

1. `store.init(filesDir)` → in-process core + RPC.
2. `conn = vpnExtension.createVpnConnection(this.context)`.
3. `conn.create(VpnConfig)`:
   - addresses: `172.19.0.1/30` (+ `fdfe:dcba:9876::1/126` when IPv6 is on)
   - routes: `0.0.0.0/0`, `::/0` (`isDefaultRoute: true`)
   - dnsAddresses: configured DNS + `172.19.0.2` (+ `fdfe:dcba:9876::2`)
   - mtu from settings (default 9000), `isIPv4Accepted`, `isIPv6Accepted`, `isBlocking: false`
   → returns the TUN `fd`.
4. `conn.protectProcessNet()` (API 22+) excludes the extension process from the tunnel so all
   core sockets go out physically. The per-fd callback registered via `concord_set_platform_host`
   additionally calls `conn.protect(fd)` best-effort (it is async, the callback is synchronous; the
   process-level protection is the guarantee).
5. `native.adoptFd(fd)` hands the TUN fd to the core (concord capability `tun.inherited`), then the
   selected profile is applied (`config.apply` + `engine.start`).
6. `onDestroy()` → `clearProtectCallback`, `conn.destroy()`, `core.stop()`.

**Status: compile-verified only — no device attached.**

## 7. Verification boundary

- `hvigorw assembleHap` → `entry/build/default/outputs/default/entry-default-unsigned.hap` (34.5 MB, contains real `libs/arm64-v8a/libconcord.so`).
- `cargo build --release -p concord-ohos --target aarch64-unknown-linux-ohos` → OK, `libconcord.so` 32,465,808 B ELF aarch64, 10 exported `concord_*` symbols (see `core-build-status.md`).
- Not verified: any runtime behaviour on device (VPN permission prompt, LocalSocket connect,
  handshake against the real core, TUN fd adoption, protect callbacks, UI rendering).
