# Architecture — FlClash for HarmonyOS NEXT

The native client targets FlClash v0.9.8-pre.1+2. See [migration notes](MIGRATION-0.9.8.md)
for differences from the earlier WS0–WS9 audit and the official Flutter OHOS host.

## 1. Stack

| Layer | Choice |
| --- | --- |
| UI | ArkTS / ArkUI (Stage model, API 26, phone), one `@Entry` page (`pages/Index.ets`) with section views |
| State | `AppStore` singleton (observer pattern via `subscribe()`), persisted to `filesDir/{settings,profiles}.json`; later workstreams add their own containers via `registerFeature()` (§8) |
| Core client | `ConcordCore` (+ `JsonRpc`) — JSON-RPC 2.0 over HarmonyOS `LocalSocket` (unix domain socket), TCPSocket fallback |
| Core | Concord `concord-ohos` cdylib → `libconcord.so` (Rust, `aarch64-unknown-linux-ohos`, pin `c6d556a108df6e2127832515b945c9c2cc086fa1`) |
| Bridge | `libconcordbridge.so` — NAPI module (`entry/src/main/cpp/napi_init.cpp`) wrapping the C ABI of `bins/ohos` + `crates/ffi` |
| VPN | `FlClashVpnExtension` (`VpnExtensionAbility`, type `vpn`) using `@ohos.net.vpnExtension` |

### Local profile worker

`native.profile` queues N-API work on a background thread. The patch in
`core/patches/profile-host.patch` links the pinned concord-compose and concord-config crates
into concord-ohos. An import or preview reads the source without starting the engine.
Normal application, Mesh and MITM call `ConcordCore.applyCompose`. The worker composes
the recipe, writes a temporary file in the app sandbox, renames it to
`flclash-effective.yaml`, and returns its path and SHA-256. The engine checks the digest
when loading the whole file. The local recipe and decryption key stay off the RPC connection.
The Tailscale implementation is built into Rust. No Go sidecar is packaged.

## 2. Single-core session wiring (WS0)

A Concord core **listens once per process** (`concord_listen_stop` is final: a later
`concord_listen` returns `-7`; `crates/ffi/src/listen.rs`) and two cores over one home fight
over config/MITM state. So exactly one process owns the core at a time:

```
UI process (role 'ui', EntryAbility → AppStore.init(filesDir, 'ui'))
  filesDir/concord-session.json exists?
    yes → ConcordCore.connectExternal(socket, token, filesDir)        [VPN on: extension owns the core]
    no  → ConcordCore.startLocal(filesDir, publishSession=false)      [VPN off: UI owns a local core]
  every 2 s (OWNER_POLL_MS) + EntryAbility.onForeground:
    AppStore.syncCoreOwner()
      session file appears  → releaseLocalForExtension() (if local) → connectExternal()
      session file gone     → closeExternal() → try local core again (see limitation below)

VpnExtension process (role 'extension', VpnExtension.onCreate → AppStore.init(filesDir, 'extension'))
  ConcordCore.startLocal(filesDir, publishSession=true)
    native.startCore()  ── concord_start()
    native.listenStart(filesDir/concord.sock, token)  ── concord_listen()
    dial + handshake → core.hello → core.init (only if state == "created")
    CoreSession.write() → private session file (socket, token, independent diagnosticId, zero start stamps)
  vpnExtension.createVpnConnection(ctx) → conn.protectProcessNet() + native.setProtectCallback(cb)
  ProfilesState.applySelectedForCore() → apply selected recipe before redirecting traffic
  conn.create(VpnConfig) → TUN fd → conn.protectProcessNet()
  native.adoptFd(fd) → concord_adopt_fd → handle
  core.tunStart(handle, mtu, addrs, dns) → tun.start {source:{kind:"inherited", handle}}   [starts inherited TUN + engine]
  markTunnelRunning() → validate and stamp once, start extension diagnostics and network reconciliation
  core.engineStart() → engine.start                                                       [reconciles listeners; idempotent]

VpnExtension.onDestroy (teardown order)
  native.clearProtectCallback()
  core.tunStop()      tun.stop      (host-owned TUN released, engine stopped inside the core)
  core.engineStop()   engine.stop
  remove owned session and socket before the system can terminate the process
  conn.destroy()      VpnConnection.destroy()
  core.stop()         native.listenStop() + rpc.close()
  exit extension process (process.ProcessManager.exit) — the process's core has listened and can never listen again
```

`VpnManager.start()` (UI side) calls `ConcordCore.releaseLocalForExtension()` **before**
`vpnExtension.startVpnExtensionAbility(...)`: the UI's local listener is stopped
(`concord_listen_stop` + rpc close) and its session is retired, then the store monitor dials the
extension's listener as soon as the session file appears. `VpnManager.stop()` asks the extension
to stop; the monitor notices the session file disappearing and drops the external session.

**Known limitation (ABI, not choice):** because a core listens once per process, after the UI
process has handed its local core over to the VPN extension it cannot open a *new* local listener
in the same process once the VPN stops. `AppStore.syncCoreOwner()` then leaves `coreOwner='none'`,
`coreDetail` explains it, and restarting the app (or the system recreating the UI process) restores
the VPN-off local core. While the VPN is on everything (config.apply, proxy.select, streams) goes
to the extension's core through the same RPC session.

The session file is written atomically (temp + `renameSync`) into the app-private `filesDir`;
SDK 26 `@ohos.file.fs` has no `chmodSync` and `@ohos.fileio` is deprecated since API 9, so no
explicit 0600 is set on the JSON file (the unix socket itself is created 0600 by concord).

## 3. Concord IPC protocol (`services/JsonRpc.ets`)

From `crates/ipc/src/auth.rs`, `crates/ipc/src/frame.rs`, `crates/ffi/src/listen.rs`:

1. Client → core: `u32le(16)` + 16-byte random nonce (`initiator`).
2. Core → client: `u32le(48)` + 16-byte `responder` nonce + 32-byte proof
   `HMAC-SHA256(key = token_ascii, "concord-ipc/1" ‖ 0x02 ‖ initiator ‖ responder)`.
3. Client verifies (constant time), replies `u32le(32)` +
   `HMAC-SHA256(token, "concord-ipc/1" ‖ 0x01 ‖ initiator ‖ responder)`.
4. Frames: `u32le(len)` + UTF-8 JSON. Requests `{jsonrpc:"2.0", id, method, params}`;
   responses `{jsonrpc:"2.0", id, result}` or `{jsonrpc:"2.0", id, error:{code,message,data}}`;
   notifications `{jsonrpc:"2.0", method, params}`.

`token` must be exactly 32 lowercase hex digits (`Token::parse`), generated with
`cryptoFramework.createRandom().generateRandomSync(16)`. Frames are processed sequentially through
a promise chain so async HMAC verification stays ordered. Frames above 64 MiB are rejected.

`JsonRpcClient` API: `callWithId(method, params?, timeoutMs?) → {id, promise} | null` (id known
synchronously, needed for `$/cancel {id}`), `call(...)`, `notify(method, params?)` (one-way:
`$/credit`, `$/cancel`), `close()`, `setNotificationListener`, `setDisconnectListener`.
Error responses become `RpcError(message, kind, code, data)` where **`kind = error.data.kind`**
(`invalid_params | unsupported | not_found | rejected | conflict | cancelled | timeout |
unavailable | payload_too_large | internal`) — branch on `err.kind`, never on the numeric code.
`id: null` error replies (payload_too_large / still_in_flight) are dropped.

## 4. Stream layer (`services/ConcordCore.ets`)

Concord's stream protocol (`crates/rpc/src/session.rs`, `pump.rs`, `envelope.rs`):

| Step | Wire |
| --- | --- |
| open | request `*.watch` with `params` incl. `credit: 0` → result `{"sub": N, "snapshot": …}` (snapshot absent for `log.watch`/`dns.watch`/`events.watch`) |
| credit | client notification `$/credit {"sub": N, "n": batches}` — the watch starts with 0 permits; ConcordCore grants 4 right after the open answer |
| event | core notification `$/event {"sub": N, "seq": S, "data": [ …events… ], "dropped"?: D}` |
| resync | `$/event {"sub": N, "seq": S, "resync": true}` — the core ended the stream; drop held state, re-open the same watch after 50 ms |
| backpressure | one batch consumes one credit; when 2 batches are owed (`WATCH_CREDIT_REFILL_AT`, FlClash `_initialCredit ~/ 2`) the client sends `$/credit {"sub": N, "n": owed}` |
| cancel | client notification `$/cancel {"id": <watch request id>}` |

`ConcordCore` keeps a subscription registry: `WatchDef` per `StreamKind`
(`engineState | traffic | proxies | connections | logs | dns | route | mesh | events`)
with `sub id → WatchDef` (`bySub`). One active subscription per kind; re-subscribing replaces and
`$/cancel`s the old one. On disconnect (`onDisconnect`) sub ids are detached but the definitions
stay, and `afterHandshake → resubscribeAll()` re-opens them on the next session (external connect
or reconnect), delivering a fresh snapshot to the same typed handlers. Resync re-opens a single
watch the same way.

Typed sinks (register with `onEngineStatus`, `onTraffic`, `onProxies`, `onConnections`, `onLog`,
`onDns`, `onRoute`, `onMesh`, `onEvents`, `onDelayRun`; `AppStore` wires them in `wireCoreSinks`):

| Stream | Snapshot | Events | Sink |
| --- | --- | --- | --- |
| `engine.state` | `EngineStatus {state, kind?, faults?}` | same | `EngineStatusSink` |
| `traffic.watch {intervalMs, onlyProxy, changesOnly}` | `Traffic {up, down, totalUp, totalDown}` | same | `TrafficSink` |
| `proxy.watch` | `ProxyGroups {order, groups[GroupInfo], nodes[NodeInfo]}` | `ProxyDelta {order?, groups?, nodes?, removed?}` | `ProxiesStateSink` (ConcordCore reduces snapshot+deltas into the current `ProxyGroups`) |
| `connection.watch {counters}` | `ConnectionSnapshot {connections[ConnectionInfo]}` | `ConnectionDelta {opened, closed, counters, ended}` | `ConnectionsSink(snapshot|null, delta|null)` |
| `log.watch {level?, ignoreLogLevel?}` | — | `LogEntry {level, time, text}` | `LogSink` |
| `dns.watch` | — | `DnsEntry` | `DnsSink` |
| `route.watch` | `RouteStamp` | same | `RouteSink` |
| `mesh.watch {network}` | `MeshStatus` | same | `MeshSink` |
| `events.watch {delays, state}` | — | `CoreEvent` | `EventsSink` |

`ConnectionDelta` apply order is the contract from `live.rs`: `opened` (a repeat replaces) →
`counters`/`ended` → `closed` removes. `ConcordCore.snapshot(method, params?)` opens a watch just
for its snapshot and `$/cancel`s it immediately (FlClash `CoreClient.snapshot`).

DTO parsing lives in **`services/models/CoreModels.ets`** (pure, no HarmonyOS imports) and mirrors
the concord pin schema: `ProxyGroups`/`ProxyDelta`, `ConnectionSnapshot`/`ConnectionDelta`/
`ConnectionInfo`, `Traffic`, `LogEntry`, `EngineStatus`, `CoreStats` (real field names: `rss`,
`process`, `connections: ConnectionStats {open, udpFlows, natSlots, …}`, `dns`, `rules`, `tun`,
`runtime`, `tailscale`, `sharedIdleBytes`; `core.stats {view: "summary"|"detail"}`), `GeneralState`
(all keys of `crates/proto/src/types/state.rs`, incl. `tun: TunState`, `selections`, `fellBack`),
`RuleEntry {type, payload, target}`, `DelayResult`, `DnsEntry`, `RouteStamp`, `MeshStatus`,
`CoreEvent`, `WarningInfo`, `ProxyState`. `services/Models.ets` re-exports them and keeps the
legacy UI row types (`ConnectionItem`, `LogItem.message`, `ProxyGroup`, `RuleItem.proxy`,
`CoreStats.memoryBytes` alias) so existing views keep compiling until their workstream rewrites
them.

RPC surface on `ConcordCore`: `engineStart/Stop/State`, `capabilities`, `lastWarnings`, `stats`,
`general`, `applyConfig`, `applyCompose` (`config.apply source.whole`), `tunStart`, `tunStop`,
`patchConfig`, `decryptConfig`, `localProfile`, `selectProxy`,
`proxyDefinition`, `proxyGroups`, `proxyStates`, `delayTest`, `listRuleEntries/listRules`,
`closeConnections/closeAllConnections`, `clearDnsCache`, `resetNetwork`, `geoUpdate`,
`providerList/providerUpdate`, `decodeLinks(lines)`, `watchProxies/watchConnections/watchLogs/
watchTraffic/watchEngineState/watchDns/watchRoute/watchMesh/watchEvents/watchDelayRun`,
`unwatch(kind)`, `snapshot`, `request(method, params?, timeoutMs?)`.

## 5. AppStore (`services/AppStore.ets`)

Holds the live UI state derived from the sinks: `proxyState` + `groups` (UI projection
`proxyGroupsToUi`), `connectionInfos` + `connections` (legacy `ConnectionItem` rows via
`toConnectionItem`), `logs` (cap 500), `traffic` + 60-sample histories, `engineStatus`,
`dnsEntries` (cap 500), `coreEvents` (cap 100), `route`, `meshStatus`, `general`, `rules`,
`lastWarnings`, `coreOwner` (`none | local | extension`), `vpnActive`.

`init(filesDir, role)` → §2; `refreshAll()` re-reads `config.general`/`rule.list`/`core.lastWarnings`
and subscribes `engine.state`, `proxy.watch`, `connection.watch`, `log.watch`, `traffic.watch`
(idempotent — already-open streams are kept). `applyProfile(id)` sends `config.apply` with
`GeneralState.selections` as `selection`; `applySelectedForCore()` is the extension-process path
used before `tun.start`.

## 6. Extensibility hooks for later workstreams (WS1–WS9)

These three contracts are the ONLY places later workstreams hook into WS0-owned files.

### 6.1 `ConcordCore.get().request(method, params?, timeoutMs?)` — typed RPC passthrough

Every later WS calls any concord RPC through this (usually via its own `services/XxxApi.ets`);
back it with `Params` from `ConcordCore.ets` or a plain `Record<string, Object>`:

```ts
const result = await ConcordCore.get().request('probe.outboundIp',
  new Params().set('proxy', name).set('urls', urls).set('timeout', 5000).build());
// rejects with RpcError; branch on err.kind ('not_found', 'unsupported', 'unavailable', ...)
```

Streams not yet exposed (e.g. `mitm.query`) can be opened with `request` too — a `*.watch` call
just returns `{sub, snapshot}` — but the built-in stream kinds above (incl. `watchDns`,
`watchMesh`, `watchEvents`, `watchDelayRun`, `unwatch`) already cover the dispatch list.

### 6.2 `AppStore.registerFeature(state: FeatureState)` — per-WS reactive state

`services/state/FeatureState.ets` exports `abstract class FeatureState` (`key`, `attach(host)`,
optional `onCoreConnected()`, `onCoreDisconnected()`, `dispose()`) and `FeatureHost`
(`core`, `filesDir`, `requestRender()` → `AppStore.notify()`).

```ts
export class ProxiesState extends FeatureState {
  readonly key: string = 'proxies';
  attach(host: FeatureHost): void {
    host.core.onProxies((state: ProxyGroups) => { /* keep own view state */ host.requestRender(); });
  }
}
AppStore.get().registerFeature(new ProxiesState());   // call from a page aboutToAppear or module init
```

Rules: features never edit `AppStore.ets`; `registerFeature` is idempotent per key;
`onCoreConnected`/`onCoreDisconnected` fire on every core session transition (including the
local↔extension hand-over), so features re-fetch with `request()` when needed. `AppStore` also
exposes `getFeature(key)`, `unregisterFeature(key)`.

### 6.3 `pages/SubPages.ets` — append-only sub-page registration (single route system)

Canonical registry: **`services/SubPageRegistry.ets`** (WS1) — `registerRoute(id, titleKey,
builder, icon)` where `builder` is `WrappedBuilder<[SubPageArg]>`, `titleKey` a `K.*` from
`services/Strings.ets`, `icon` a `Resource | null`. `components/Shell.ets` owns the sub-page
stack and renders `SubPageRegistry.get().get(id)` (title via `Strings.t(titleKey)`, body via
`builder.builder(SubPageArg)`, or a "coming soon" placeholder when `builder` is null).
`components/SubPageBuilders.ets` registers the shell's built-in routes (`requests`, `resources`,
`logs`, `usage`, `settings`, `theme`, `language`, `rules`) in `registerBuiltInPages()`.
(WS0's former `SUB_PAGES`/`findSubPage` array was removed during INT1 — do not reintroduce it.)

Startup order (Shell.aboutToAppear): `registerBuiltInPages()` → `registerAppSubPages()`
(`pages/SubPages.ets`). Re-registering an id replaces the entry, so a workstream may also fill a
built-in placeholder by registering the same id (e.g. `usage`, `resources`).

**Recipe for a workstream — APPEND-ONLY, one block per WS at the END of
`registerAppSubPages()`, never edit or reorder earlier blocks:**

1. In your own component file export a global `@Builder` taking `SubPageArg`:

   ```ts
   @Builder
   export function generalPageBuilder(_arg: SubPageArg) {
     GeneralPage()
   }
   ```

2. Import the builder in `pages/SubPages.ets` and append one line:

   ```ts
   SubPageRegistry.get().registerRoute('general', K.general,
       wrapBuilder(generalPageBuilder), $r('app.media.ic_settings'));
   ```

   `'general'` is the route id pushed via `Shell.push(route)` / `ToolsPlaceholder` /
   `MoreSheet` `onSelect`; `K.general` must exist in `services/Strings.ets` (the string table is
   generated from FlClash v0.9.7 l10n by `tools/gen_l10n.py`).

No other file changes are needed to expose a sub-page (no edits to `Shell.ets`,
`Index.ets`, or `SubPageBuilders.ets`).

### 6.4 Ownership

| File | Owner |
| --- | --- |
| `services/JsonRpc.ets`, `ConcordCore.ets`, `Models.ets`, `models/CoreModels.ets`, `AppStore.ets`, `CoreSession.ets`, `VpnManager.ets`, `state/FeatureState.ets`, `vpnextension/VpnExtension.ets`, `entryability/EntryAbility.ets`, `entry/src/main/cpp/*` | WS0 (done; later WS do not edit — use §6.1–6.3) |
| `pages/SubPages.ets` | integration thread (append-only by each WS — §6.3) |
| `services/SubPageRegistry.ets`, `SubPageBuilders.ets`, `Shell.ets`, `MoreSheet.ets`, `ToolsPlaceholder.ets`, `ThemePage.ets`, `LanguagePage.ets`, `components/common/*`, `services/ThemeManager.ets`, `SettingsStore.ets`, `Strings.ets`, `l10n/*`, `pages/Index.ets`, `resources/**/{string,color}.json`, `resources/base/media/*`, `AppScope/**`, `tools/gen_*.{py,swift}` | WS1 (done) |
| `components/{Dashboard,Proxies,Profiles,Rules,Connections,Logs,Settings}View.ets` | WS6/WS4/WS3/WS5/WS2 rewrites |

## 7. NAPI bridge (`entry/src/main/cpp/napi_init.cpp`)

Exports (module name `concordbridge`, file `libconcordbridge.so`):

| JS name | Concord symbol | Notes |
| --- | --- | --- |
| `startCore()` | `concord_start()` | 0 = running; idempotent |
| `listenStart(path, token)` | `concord_listen(path, token)` | returns 0, or `-1..-7` (`-7` = this core has listened and stopped already) |
| `ownsListener()` | — | Compares the current socket device and inode to the successful bind before unlinking |
| `listenStop()` | `concord_listen_stop()` | final for the process: the core listens once |
| `adoptFd(fd)` | `concord_adopt_fd(fd)` | returns the u64 handle as decimal string (`""` on failure); the core owns/closes the fd |
| `setProtectCallback(cb)` | `concord_set_platform_host(&host)` | `cb(duplicateFd, requestId)` dispatches SDK protection through a bounded threadsafe function |
| `finishProtect(requestId, ok)` | — | Resolves the worker wait after SDK completion. Refuses on cancellation, overload or a 3 s timeout |
| `protectFailures(timeoutsOnly)` | — | Process counters for refused requests and timeouts |
| `clearProtectCallback()` | `concord_set_platform_host(NULL)` | |
| `bridgeVersion()`, `lastError()` | — | diagnostics |

When `entry/libs/arm64-v8a/libconcord.so` is absent the script compiles the bridge **without**
`FLCLASH_HAVE_CONCORD`, and every function behaves as "core unavailable" (`startCore` → -1,
`lastError` explains). The app then builds and renders in the "core not connected" state.

Why two `.so` files: `bins/ohos` sets `-Wl,-soname,libconcord.so` for the core, while an ArkTS
NAPI import needs a file named after its module (`libconcordbridge.so`). The bridge links
`-lconcord` from the same directory, so the loader resolves it next to the bridge inside the HAP.

## 8. VPN extension (`vpnextension/VpnExtension.ets`)

See §2 for the order. Details:

- `VpnConfig`: addresses `172.19.0.1/30` (+ `fdfe:dcba:9876::1/126` when IPv6 is on), default
  routes `0.0.0.0/0` + `::/0`, DNS configured server + `172.19.0.2` (+ `fdfe:dcba:9876::2`),
  MTU from settings, `isBlocking: false`.
- `tun.start` gets `address` as CIDR prefixes (`172.19.0.1/30`; concord parses `Prefix`) and
  `dns` as plain servers; `mtu` from settings. On success the core starts the inherited TUN and
  the engine; `engine.start` follows to reconcile listeners.
- `config.apply` of the persisted selected profile happens **before** `tun.start`; the selection
  map comes from the core's own `config.general` `selections`.
- Teardown: `tun.stop → engine.stop → remove owned publication and socket → conn.destroy() → listenStop`;
  then the extension process exits so the next VPN session gets a fresh core (§2 limitation).

**Status: compile-verified only — no device attached.**

## 9. Verification boundary

- `bash scripts/build-hap.sh` → **BUILD SUCCESSFUL** (after WS0 + WS1 merged into main, INT1),
  `entry/build/default/outputs/default/entry-default-unsigned.hap` (36,007,565 bytes ≈ 34.3 MiB;
  sha256 `63120e56…d73b5`) containing `libs/arm64-v8a/{libconcord.so, libconcordbridge.so,
  libc++_shared.so}`, `resources.index`, `ets/modules.abc`.
- `node tools/protocol_check.mjs` → 43 checks over `services/models/CoreModels.ets` using concord's
  own wire samples (`crates/rpc/tests/rpc.rs`, `crates/ipc/tests/socket.rs`,
  `crates/proto/src/tests.rs`, `crates/controller/src/shapes.rs`): watch open `{sub, snapshot}`,
  `$/event` batches (data/dropped/resync), credit ledger, ProxyGroups+ProxyDelta, Connection
  snapshot/delta/counters/ended, Traffic, LogEntry, CoreStats, GeneralState, RuleList,
  EngineStatus, RpcError kinds, DnsEntry/RouteStamp/CoreEvent/MeshStatus/DelayRun.
- Not verified: any runtime behaviour on device (VPN permission prompt, LocalSocket connect,
  handshake against the real core, `$/credit` flow against the core pump, resync, TUN fd
  adoption, protect callbacks, the extension→UI session hand-over timing, UI rendering).
