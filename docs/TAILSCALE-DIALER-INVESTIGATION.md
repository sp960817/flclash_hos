> Historical record for v0.9.7. For v0.9.8-pre.1+2 and Concord `c6d556a`, see [migration notes](MIGRATION-0.9.8.md). Old pins, patches and device results below belong to the original audit.

# Tailscale Direct front-proxy failure on HarmonyOS — investigation

Status: root cause identified from code + device logs on **ACO-AL00** (HarmonyOS
`7.0.0.136(SP6C00E136R5P2)`, API 26), app `com.flclash.harmony` 0.9.7 debug, profile
`6ad21e8c-1ea1-45e9-957b-e8eb62e1249e` (`bwg-clash-v4`). A minimal app-side workaround
is on branch `swarm/tailscale`; the proper fix belongs in Concord / the HarmonyOS host.

## 1. Symptom

With **Tailscale → 前置代理 (`tailnetProxy`) = 直连 (Direct)** the node stays stuck
at "连接中…" ("正在向控制服务器获取网络信息。"/starting). Choosing any node/group
(e.g. `节点选择`) connects immediately ("已连接").

Reproduced on device without reinstalling or wiping data:

1. Initial state: `files/prefs.json` had
   `"tailscale.dialer.6ad21e8c-1ea1-45e9-957b-e8eb62e1249e":"节点选择"`; Tailscale
   page showed `已连接`.
2. UI: 前置代理 → 直连. `prefs.json` became
   `"tailscale.dialer.6ad21e8c-1ea1-45e9-957b-e8eb62e1249e":""`. After 15 s / 2 min
   the page still showed `连接中…`; the status panel showed
   `正在连接 Tailscale / 正在向控制服务器获取网络信息。`.
3. UI: switch back to `节点选择` → `已连接` within seconds. (Original setting restored.)

## 2. What is sent for Direct vs node proxy (app side)

Both official FlClash v0.9.7 and our app model "Direct" as **no `dialer-proxy`**:

- Official: `lib/views/config/tailscale.dart` `_choose` stores
  `tailscaleDialerProxy = choice.isEmpty ? null : choice`; `lib/common/recipe.dart:502-516`
  `_meshEntries` builds `{'tailscale': {...tailscale.coreJson(), 'dialer-proxy': ?dialer}}`
  (`null` omits the key). `lib/models/config.dart:679-689` `coreJson()` is
  `{enable, accept-routes, ephemeral, exit-node-allow-lan-access, hostname?, auth-key?,
  control-url?, exit-node?}`.
- Ours: `entry/src/main/ets/services/models/MeshModels.ets:266-292`
  `TailscaleSettings.toCoreParams` is the same port; `IntegrationHooks.ets:136-148`
  `devicePatch` inserts `{op:"replace", path:"/mesh", value:{tailscale: ...}}` into the
  Recipe; `ActiveRecipe.ets:29-37` sends it with `config.apply {source:{compose:
  {compose, selection, options, tailscaleInbound}}}`. `MeshState.setDialer`
  (`services/state/MeshState.ets:279-292`) stores the choice and re-applies the active recipe.

Observed payloads (same shape both ways):

| Choice | `mesh.tailscale` sent to `config.apply` | Concord `TailscaleMesh.dialer_proxy` | Go `node_config.via` |
| --- | --- | --- | --- |
| 直连 / Direct | `{enable:true, accept-routes:true, ephemeral:false, exit-node-allow-lan-access:false}` (no `dialer-proxy`) | `""` | `false` |
| 节点选择 | `{..., dialer-proxy:"节点选择"}` | `"节点选择"` | `true` |

So the app side matched official FlClash; the divergence is inside Concord/tsnet on OHOS.

## 3. Core paths (Concord pin `75f4014`)

Concord is built into `entry/libs/arm64-v8a/libconcord.so` + `libconcord_tsnet.so` from
`/Users/siiloo/Documents/flclash_hos-charlie/core/concord` (pin checked in `core/concord.pin`,
built via `scripts/build-tsnet-ohos.sh`, Go fork `ohos-go`, `GOOS=openharmony`).

### Direct (`dialer_proxy == ""`)

- `crates/mesh/src/service_start.rs:284` sends `"via": !ts.dialer_proxy.is_empty()` → `false`.
- `crates/tsnet/go/main.go:563-583`: with `!Via`, `tsnet.Server.Dialer` is
  `hostDialer(n.dial)`; `ControlFunc: n.socketControl`, `PortMapDialer: nil`.
- `crates/tsnet/go/dial.go:11-64` `n.dial` is a **Go `net.Dialer{Control: n.control(false)}`**:
  Go resolves the control/DERP hostname through `cts_call_lookup` and opens the TCP socket
  itself with Go's runtime (raw syscalls), then calls `n.control` → `n.prepare` →
  `cts_call_prepare_socket` (`main.go:141-181`).
- Rust `on_prepare_socket` (`crates/tsnet/src/lib.rs:572-590`) → `Bridge::prepare_socket`
  (`crates/mesh/src/tunnel.rs:317-340`) → `Sockets::prepare_foreign` / `Sockets::route`
  (`crates/net/src/sockets.rs:213-224, 311-320`) → `OhosPlatform::protect`
  (`bins/ohos/src/platform.rs:71-79`) → `CHost::protect` (`platform.rs:40-48`, uses
  `tokio::task::block_in_place`) → C++ `ProtectThunk` (`entry/src/main/cpp/napi_init.cpp:83-97`)
  → N-API JS callback in `vpnextension/VpnExtension.ets:172-188` →
  `conn.protect(socketFd)`.

### Node proxy (`dialer_proxy != ""`)

- `via: true` → `main.go:564-567` sets `dial = n.via.dial`.
- Control/DERP TCP goes through `Via::open(Through::DialerProxy)` (`crates/mesh/src/via.rs`),
  which runs a Rust task that calls `DialEnv.nodes.dial_via(proxy, …)`, i.e. Concord's own
  `Sockets` socket factory (`crates/net/src/sockets.rs`), not Go's `net.Dialer`.

## 4. Device evidence

Device: `hdc list targets` → `192.168.1.104:42021`; `const.product.model=ACO-AL00`,
`const.ohos.apiversion=26`. Logs were read with `hdc shell hilog -x` and decoded persisted
`/data/log/hilog/hilog.*.gz` with the SDK `hilogtool` + on-device dictionary
(`hilog_dict.20261226-172119.zip`), plus the app's own Logs page (`log.watch`, DEBUG level).

### 4.1 Direct fails in the core log

DEBUG logs from `log.watch` while Direct is selected:

```
15:13:17.448 [Tailscale](TAILSCALE) Received error: fetch control key: Get "https://controlplane.tailscale.com/key?v=152": context deadline exceeded
15:13:17.448 [Tailscale](TAILSCALE) health(warnable=login-state): error: You are logged out. The last login error was: fetch control key: Get "https://controlplane.tailscale.com/key?v=152": context deadline exceeded
15:13:17.447 [Tailscale](TAILSCALE) control: [v1] TryLogin: fetch control key: Get "https://controlplane.tailscale.com/key?v=152": context deadline exceeded
15:19:23.434 [Tailscale](TAILSCALE) Received error: fetch control key: Get "https://controlplane.tailscale.com/key?v=152": context deadline exceeded
```

(Repeats every retry backoff; `tsnet starting with hostname "localhost"` and
`state: NoState` appear at startup. The same URL works when 节点选择 is selected.)

### 4.2 The Go control socket is captured by our own TUN

After re-enabling Tailscale with Direct (`15:11:06`), the app Logs page showed:

```
15:11:07.219 [TCP] 172.19.0.1:52828 --> 192.200.0.113:443 match Match using 节点选择[DC9-AnyTLS-主力]
15:11:11.246 [TCP] 172.19.0.1:52834 --> 192.200.0.113:443 match Match using 节点选择[DC9-AnyTLS-主力]
```

`172.19.0.1` is the VPN TUN address (`VpnExtension.ets` `ipv4Address`, prefix /30).
`192.200.0.113` / `192.200.0.102` reverse-resolve to `lb.fra.tailscale.com` (Tailscale
control plane). `/proc/net/tcp` on the VPN process showed the corresponding app-owned flow:

```
172.19.0.1:57978 -> 192.200.0.113:443 st=01 uid=20020389   (ESTABLISHED in the TUN stack)
```

So the Direct control TCP connection, opened by Go's `net.Dialer`, was **not excluded from
the VPN**: its SYN entered the TUN and was handled by Mihomo's rule engine (`MATCH → 节点选择`).
Meanwhile the working Rust-socket connections use the physical address `192.168.1.104`
(e.g. `192.168.1.104:58142 -> 192.243.117.135:27497` for the AnyTLS node).

### 4.3 Why `protect` did not exclude the Go socket

Hilog around the same attempt (`hilog.630.20261228-151027.gz`):

```
15:11:07.936 11131 53958 I NetsysFwmark: HookSocket ProtectFromVpn 20748      <- Rust/libc socket
15:11:07.937 11131 11131 I NETMANAGER_EXT: enter VpnConnectionExt Protect
15:11:07.944  1090 48596 I NetworkVpnManager: Protect vpn tunnel successfully.

15:11:11.240 11131 11131 I NETMANAGER_EXT: enter VpnConnectionExt Protect      <- Go control socket
15:11:11.245  1090 48596 I NetworkVpnManager: Protect vpn tunnel successfully.  <- NO HookSocket line
```

Every socket created through the process's libc/netsys path logs
`NetsysFwmark: HookSocket ProtectFromVpn <fd>` at creation and is successfully kept out of
the VPN (Rust `Sockets`, proxy connections, DoH). The socket created by the Go runtime for
`n.dial` never appears in `HookSocket`, because Go opens it with direct syscalls instead of
libc/netsys. The per-fd `VpnConnection.protect(fd)` call is acknowledged by netmanager
("Protect vpn tunnel successfully.") but does not keep that socket out of the TUN: the TUN
flow log appears at `15:11:11.246`, 1 ms later. `protectProcessNet()` was also called
successfully (`protectProcessNet ok`) at extension start but did not cover this Go socket.

Note: `tokio::task::block_in_place` in `CHost::protect` is **not** the failure — outside a
Tokio runtime it simply calls the closure (`vendor/tokio/src/runtime/scheduler/multi_thread/worker.rs:
`(NotEntered, false) => outside runtime, blocking fine`), and the protect call completes
(log `Protect vpn tunnel successfully`). The failure is that the VPN does not apply the
protection to a raw Go-created fd, so the socket's traffic is routed into our own TUN.

### 4.4 Why Direct works on other phones

- On Android the tsnet Go library is compiled with `GOOS=android`, so
  `crates/tsnet/go/protect_android.go` is active: `netns.SetAndroidProtectFunc(protectAny)`
  (and `netmon.RegisterInterfaceGetter(interfaces)`) protects every socket Tailscale opens,
  including Go/netns sockets. OHOS compiles `GOOS=openharmony`, which only matches
  `protect_other.go` (`//go:build !android` → empty `installPlatform()`), so the netns
  protect hook is absent.
- On Android `VpnService.protect(fd)` protects any fd at the kernel level. On HarmonyOS the
  netmanager/netsys fwmark hook (`NetsysFwmark: HookSocket`) only knows sockets created
  through the process's hooked libc path; Go's direct-syscall socket is invisible to it and
  `conn.protect(fd)` has no effect on its routing.

### 4.5 Why node proxy works

With `dialer-proxy` set, control/DERP TCP is opened by Concord's Rust `Sockets` factory
(libc-created sockets, `HookSocket` applies protection) and then carried through the chosen
outbound. That path is protected, so the control connection reaches the Tailscale API and
the node goes `running` (`已连接`).

## 5. Root cause

**Direct front-proxy (`dialer-proxy` absent) makes tsnet dial the Tailscale control/DERP
TCP through Go's own `net.Dialer`. On HarmonyOS the VPN's protection cannot exclude these
Go-created sockets from the TUN (no libc/netsys hook association; `VpnConnection.protect(fd)`
reports success without effect), so the control connection is captured by FlClash's own TUN,
loops back through the profile rules (`MATCH → 节点选择`), and times out
(`fetch control key ... context deadline exceeded`).** Choosing a node proxy moves the
control/DERP dial into Concord's Rust `Sockets` factory, whose sockets are protected, so it
connects. Other phones (Android) don't hit this because Android's `VpnService.protect`/
`netns` hook covers Go sockets. Our ArkTS payload matched FlClash v0.9.7 exactly; the defect
is in the OHOS tsnet direct-dialer / platform-protect integration (Concord pin 75f4014).

## 6. Fix

### Proper (Concord / native, recommended upstream)

1. In Concord's OHOS tsnet integration, make Direct control/DERP use the protected Rust
   socket factory instead of Go's `net.Dialer`: e.g. let `node_config` carry a direct-via
   mode (`Via` with an optional proxy) so `Via::open(Through::DialerProxy)` dials the
   destination via the built-in `DIRECT` leaf (`dial_tcp` on `DialEnv.sockets`), or
   otherwise avoid Go-created direct sockets on OHOS.
2. Alternatively, on OHOS protect Go-created fds for real (native VpnService/netsys call or
   synchronous/awaited `conn.protect` with a mechanism that works for raw sockets) and add
   the OHOS equivalent of `protect_android.go` (netns protect + interface getter).
   `protectProcessNet()` alone did not cover the Go socket in our test.

### Minimal app-side workaround (implemented on this branch)

`MeshModels.ets:215, 268-271`: for the "Direct" choice, emit the built-in outbound name as
`dialer-proxy: "DIRECT"` instead of omitting the key:

```ts
const dialer = TailscaleSettings.dialer(profileId);
out['dialer-proxy'] = dialer !== '' ? dialer : DIRECT_DIALER; // DIRECT_DIALER = 'DIRECT'
```

Why this works with Concord 75f4014:

- `"DIRECT"` is always registered as a built-in direct leaf (`crates/group/src/outbounds/build.rs:
  280`, `crates/group/src/bridge.rs:25-26`, `crates/proxy/src/builtin.rs:13-24`).
- Non-empty `dialer-proxy` sets `node_config.via = true` (`crates/mesh/src/service_start.rs:284`),
  so tsnet sends control/DERP TCP through `Via::open` → `Outbounds::dial_via("DIRECT", …)`
  → `direct::Direct::connect` → `dial_tcp` on `DialEnv.sockets` (Rust `Sockets`, `protect`
  works). No proxy hop is added; it is still a direct connection, and `underlay` counts as
  direct (`counts_direct`).
- `mesh.tailscale.dialer-proxy` validation only forbids `TAILSCALE`
  (`crates/config/src/mesh.rs`), and `DIRECT` is already reserved from user dialer picks
  (`dialerTargets` in `MeshModels.ets`).

Trade-off: the wire payload for Direct now includes `dialer-proxy:"DIRECT"`, which differs
from official FlClash's omitted key. If Concord gets a proper OHOS direct-via fix, this
one-line workaround can be reverted (and `tools/mesh_check.mjs` updated back).

### Checks run

- `node tools/mesh_check.mjs` → PASS (updated Direct assertion: `compose['dialer-proxy'] === 'DIRECT'`).
- `node tools/recipe_check.mjs` → PASS.
- Full HAP build/device verification of the workaround is left to the integrator: this
  branch did not run `scripts/build-hap.sh` (per brief) and the installed HAP predates the
  change. On-device verification: build/install, select Direct on ACO-AL00 (or API 26
  device), confirm mesh state becomes `running`/`已连接`, no `172.19.0.1 -> 192.200.x:443`
  TUN flow, and control/DERP sockets come from `192.168.1.104` (protected).

## 7. UI parity notes (same branch, no behavior change)

Aligned `components/mesh/TailscalePage.ets`, `TailscaleStatusPanel.ets`, `register.ets`
with official `lib/views/config/tailscale*.dart` / `widgets/tailnet_hero.dart`:

- Settings: first section without a duplicate "Tailscale" header (official Scaffold title
  only), computer glyph on the Enable toggle row, status value colored per phase
  (warning for needsLogin/needsApproval, error for failed), tun-off footer below the card,
  proxy row titled 前置代理 with the chosen name as trailing value, Sign in order matches
  official (control server, then auth key); status view header title now "Tailscale" as in
  official `TailnetView`.
- Status: drawn TailnetScene (two computers + 5 dots + phase badge) for every prompt,
  centered prompt block, richer connected hero (title, status name, scene, chips
  "This device <addr>" / "x/y online", Receive/Sent figure tiles from peer rx/tx), exit
  node shows "no available devices" when there are no candidates, peer rows use computer
  glyph and success/neutral badge tone, ping is an official-style ListItem row with result
  subtitle and trailing glyph/spinner.
- Route registration icon changed to `ic_tools_tailscale`.
