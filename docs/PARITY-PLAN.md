> Historical record for v0.9.7. For v0.9.8-pre.1+2 and Concord `c6d556a`, see [migration notes](MIGRATION-0.9.8.md). Old pins, patches and device results below belong to the original audit.

# FlClash v0.9.7 → HarmonyOS NEXT parity plan

Author: parity analyst (thread #6) · Date: 2026-12-28 · Read-only on `/Users/siiloo/Documents/flclash_hos` (HEAD `4d7e2b3`, main).

## Sources actually read

| What | Where | Notes |
| --- | --- | --- |
| FlClash v0.9.7 | `/tmp/flclash_v097` (fresh `git clone --depth 1 --branch v0.9.7`, tag = `d488ab6`, 2026-12-21) | 521 Dart files, `lib/{pages,views,features,core/api,models,enum,l10n}` |
| FlClash v0.9.7 submodule pin | `git ls-tree HEAD concord` → `75f4014f32e149732979cf167485820199263400` | identical to the port's pin |
| Concord @ pin | `/tmp/parity/concord_pin` (checked out `75f4014`) | `schema/api.json`: **80 methods**, 236 `$defs`; `crates/rpc/src/{session,envelope}.rs` |
| Concord main | `/tmp/concord_scout` = `7305c41` (concord main today) | 50 commits ahead of pin; `v0.1.1` = `01235aa` is inside those 50; schema has **77 methods** |
| Port | `/Users/siiloo/Documents/flclash_hos` (main `4d7e2b3`) | 15 `.ets` files, 3 365 lines total (`wc -l` over `entry/src/main/ets/**/*.ets`); `README.md`, `docs/ARCHITECTURE.md` |
| SDK | `~/Library/Huawei/CommandLineTools/26.0.1/.../ets/api` | `@ohos.net.vpnExtension.d.ts`, `PermissionDefinitions.json`, ScanKit `@hms.core.scan.scanBarcode.d.ts` |
| Device check | `hdc list targets` → `[Empty]` | no phone / emulator attached |

## 0. Surprising facts (read these first)

1. **Concord pin is exact**: FlClash v0.9.7's `concord` submodule is `75f4014`; the port pins the same commit. **Concord main (`7305c41`) is 50 commits ahead** (through tag `v0.1.1`). API-visible changes in main that would break the port if the core is bumped: **removed** `config.compose`, `profile.preview`, `profile.clearEffect`; `engine.start` now takes `EngineStartParams {systemProxy?: "127.x.y.z:port"}`; `config.apply source.whole` gains `sha256`. Engine-side additions: EasyTier inside core (`easytier-*` crates), TrustTunnel nodes/listeners, HTTP/2+HTTP/3 CONNECT, naive over h2/h3, rquickjs 0.15 for MITM. **Recommendation: stay on `75f4014` for the parity push; v0.9.7 UI is built against the pin's 80-method API.**
2. **The stream protocol is not what the port implements.** In concord @ pin, a `*.watch` call's **result** is `{"sub": N, "snapshot": …}`; events arrive as JSON-RPC **notifications with method `$/event`** and params `{"sub":N,"seq":…,"data":[events…],"dropped"?:n}` (resync = `{"sub":N,"seq":…,"resync":true}`); the client must send `$/credit {"sub":N,"n":count}` (else the pump stalls after `credit`, default 4 batches) and `$/cancel {"id"}` to end a stream (`crates/rpc/src/session.rs`, `envelope.rs`; FlClash `lib/core/api/core_client.dart` `watch()` sends `credit:0` then grants credit as batches are consumed). The port's `JsonRpc.ets` only matches notifications whose `method` contains `traffic`/`log`/`connection`/`proxy` — **`$/event` never matches, so `proxy.watch`, `connection.watch`, `log.watch`, `traffic.watch` all return nothing usable against a real core.** `proxy.watch` snapshot is `ProxyGroups {order, groups[], nodes[]}` (not `{proxies:[…]}`), events are `ProxyDelta {order?, groups?, nodes?, removed?}`.
3. **`profile.preview` takes a Recipe, not a path.** FlClash sends `{compose: <Recipe JSON>, document?}`; the port sends `{profile:{path}}` (wrong). `Recipe.toJson()` = `{source:{path, inbounds?, system?}, script?, providers?, "host-effects"?, patch?:[{op, path, value?, if?}]}` (`lib/common/recipe.dart`). This same Recipe is the `config.apply` `source.compose` payload — it is how override / scripts / added rules / providers reach the core.
4. **`convert.decodeLinks` param is `lines`** (port sends `links`). Result `{results: [[proxy…]…]}`.
5. **`core.stats` has no `uptimeMs`/`memoryBytes`/`connections` fields.** `CoreStats {rss, process, geo, mitm, scripts, connections, dns, rules, tailscale, tun, runtime, sharedIdleBytes, …}` (objects). The port's dashboard stats read missing keys → zeros. `core.stats` takes `{view?: "summary"|"detail"}`.
6. **Error objects are `{code, message, data:{kind, …}}`**; `RpcError` in the port uses the numeric `code` string, so `err.code === 'not_found'` never matches (should read `data.kind`).
7. **FlClash v0.9.7 has no standalone Rules page.** Nav items (`lib/views/navigation.dart`): dashboard, requests, proxies, profiles, resources (`more`), logs (`more`), usage (`more`), tools. Mobile bottom bar = Dashboard / Proxies / Profiles / Tools; "More" sheet = Requests / Resources / Logs / Usage. `rule.list` is used only to resolve a connection's rule (`lib/providers/app.dart` `activeRules`, `features/connection/tracker_timeline.dart`); editable rules live per-profile (`views/config/rules.dart` = `AddedRulesView`). The port's top-level 规则 tab is extra vs v0.9.7.
8. **Locales**: `supportedLocales` = en, es, fr, ja, ko, ru, zh (7). `l10n_en.dart` / `l10n_zh.dart` each expose **1 400** string getters; the port ships 10 strings × 3 resource files and 0 UI strings outside hard-coded Chinese literals.
9. **Theme model** (`ThemeProps`, `lib/models/config.dart`): `primaryColor`, `primaryColors[]`, `themeMode (system/light/dark)`, `colorStyle (vivid/soft/monochrome)`, `pureBlack`, `sidebarBlur` (desktop), `filledPrefixIcons`, `liquidGlass` (desktop), `textScale {enable, scale}`, `systemFontFamily`. Port stores `themeMode`/`language` but the UI is a static light palette (`resources/base/element/color.json` only).
10. **HarmonyOS can do per-app VPN**: `VpnConfig.trustedApplications` / `blockedApplications` (API 23+, ≤256 bundle names) exist in SDK 26; `bundleManager.getAllBundleInfo` needs `GET_BUNDLE_INFO_PRIVILEGED` **or** `GET_BUNDLE_INFO`, and `ohos.permission.GET_BUNDLE_INFO` is `availableLevel: normal, grantMode: system_grant` (usable by a normal app). QR: `scanBarcode.startScanForResult(context, options)` exists in `@hms.core.scan.scanBarcode.d.ts` (needs `ohos.permission.CAMERA`, user_grant).
11. `engine.state` is a stream method; unary call returns the snapshot `EngineStatus {state, kind?, faults?}`.
12. `config.patch` (`ConfigPatchParams`) fields: `tun{enable,device,autoRoute}`, `allowLan`, `bindAddress`, `lanAllowedIps`, `lanDisallowedIps`, `mixedPort`, `findProcessMode`, `mode`, `logLevel`, `ipv6`, `tcpConcurrent`, `externalController`, `secret`, `externalControllerCors`, `unifiedDelay`, `authentication`, `hostCredential`, `geoAutoUpdate`, `geoUpdateInterval`, `geoxUrl`, `options{testUrl,skipCertVerify,delayTestTimeout,mitmCapture}`. No `dns` (already known).

---

## (a) FlClash v0.9.7 feature table

Status legend: **HAVE** = works in port code; **PARTIAL** = partial data/UI or wrong wire shape; **MISSING** = absent; **N/A** = desktop/Android-only. Complexity: S ≤150 lines, M 150–400, L >400 (new code estimate).

### Protocol / core session

| # | Feature | FlClash v0.9.7 file | Port | RPC methods (pin) | Cx | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| P1 | IPC handshake `concord-ipc/1` HMAC + u32le frames | `lib/core/api/socket_channel.dart`, concord `crates/ipc/src/auth.rs` | HAVE | — | — | `services/JsonRpc.ets`; matches `auth.rs` per ARCHITECTURE |
| P2 | Session bootstrap hello + init | `core_client.dart` `_hello` | HAVE | `core.hello {protocol{min,max}, client{name,version}}`, `core.init {home, sdkInt?}` | — | `ConcordCore.afterHandshake` |
| P3 | Stream subscriptions (`$/event`, `$/credit`, `$/cancel`, resync) | `core_client.dart` `watch()`, `core_watch.dart` | MISSING | all `*.watch` | M | see §0.2; blocks every live view |
| P4 | Error kinds (`error.data.kind`) | `core/api/errors.dart` | PARTIAL | — | S | `RpcError` carries numeric code; `not_found` checks broken |
| P5 | Capabilities | `core.capabilities` | HAVE | `core.capabilities` | — | raw only, no UI |
| P6 | Core stats | `core.stats {view?}` | PARTIAL | `core.stats` | S | wrong field names (§0.5) |
| P7 | Last warnings | `core.lastWarnings` | MISSING | `core.lastWarnings` | S | feeds dashboard config-warnings widget |
| P8 | Release memory / pressure / crash | `core.releaseMemory`, `core.setPressure {level}`, `debug.crash` | MISSING | same | S | low priority (memory widget, developer page) |
| P9 | Engine start/stop/state | `engine.start/stop/state` | HAVE | `engine.start`, `engine.stop`, `engine.state` | — | unary only |
| P10 | Engine state watch | `watchEngineStatus()` | MISSING | `engine.state` (stream, snapshot `EngineStatus`) | S | for run-status widget |
| P11 | Single-core wiring (UI → extension listener) | FlClash has one core per process | MISSING | — | M | `connectExternal` exists, unused; see §Architecture fix |
| P12 | TUN hand-off | `tun.start`, `tun.stop` | PARTIAL | `tun.start {source{kind:"inherited",handle}, mtu?, address[], dns[], congestionController?}`, `tun.stop` | S | start called in `VpnExtension.ets:159`; `tun.stop` never sent on destroy |
| P13 | General state | `config.general` | PARTIAL | `config.general` → `GeneralState` | S | only `tun.enable`, `mixedPort`, `mode` parsed; full keys: `seq, port, socksPort, redirPort, tproxyPort, mixedPort, allowLan, bindAddress, lanAllowedIps, lanDisallowedIps, authentication, skipAuthPrefixes, mode, logLevel, ipv6, tcpConcurrent, unifiedDelay, findProcessMode, interfaceName, routingMark, sniffing, globalUa, keepAliveIdle, keepAliveInterval, disableKeepAlive, geoAutoUpdate, geoUpdateInterval, geoxUrl, tun{enable,device,autoRoute,autoDetectInterface,dnsHijack,mtu}, selections, fellBack` |
| P14 | Apply profile (whole file) | `config.apply source.whole` | HAVE | `config.apply {source:{whole:{path,selection,options,tailscaleInbound,host?}}}` | — | `ConcordCore.applyConfig` |
| P15 | Apply Recipe (compose: script, providers, patch ops) | `common/recipe.dart`, `config.apply source.compose` | MISSING | `config.apply {source:{compose:{compose:Recipe, selection, options, tailscaleInbound, host?}}}` | L | needed by override/scripts/added rules/custom profile |
| P16 | Config patch (full) | `views/config/*`, `config.patch` | PARTIAL | `config.patch` (20 fields, §0.12) | M | port sends `tun.enable`, `ipv6`, `mixedPort` only |
| P17 | Config validate | `config.validate {profile:{path}}` | MISSING | `config.validate` | S | profile apply pre-check |
| P18 | Config decrypt | `config.decrypt {profile:{path}, key, output{inline:true}}` | HAVE | same | — | API only, no UI |
| P19 | Profile inspect | `profile.inspect {profile:{path}}` | MISSING | `profile.inspect` | S | subscription userinfo / sections |
| P20 | Profile preview | `views/profiles/preview.dart`, `profile.preview` | PARTIAL | `profile.preview {compose:Recipe, document?}` | M | port param shape wrong (§0.3) |
| P21 | Profile clearEffect | `profile.clearEffect {profileId}` | HAVE | same | — | API only; **removed in concord main** |
| P22 | Convert subscription / links | `convert.subscription`, `convert.encodeLinks`, `convert.decodeLinks` | PARTIAL | `{profile:{path}}`; `{proxies}`; `{lines}` | S | `decodeLinks` sends `links` (wrong); no UI |
| P23 | Rule list | `rule.list` | HAVE | `rule.list` | — | used for rule table |
| P24 | Delay test (single) | `delay.test {proxy, url?, timeout?, expected?}` | HAVE | same → `DelayResult {name,url,value}` | — | fixed in `342c6a8` |
| P25 | Delay run (batch stream) | `delay.run {proxies[], url?, timeout?, concurrency?, expected?}` stream `DelayRunEvent` | MISSING | `delay.run` | M | replaces N sequential `delay.test` |

### Dashboard (`lib/views/dashboard/*`, widgets enum `DashboardWidget`)

| # | Feature | FlClash file | Port | RPC | Cx | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| D1 | Status card (state, mode, profile) | `dashboard/widgets/status_card.dart`, `live_status*` | PARTIAL | `engine.state` watch, `config.general` | M | port has a basic card in `DashboardView.ets` |
| D2 | Connect / disconnect VPN button | `widgets/network_takeover.dart` (desktop), Android VPN button | HAVE | — (VpnManager) | — | works via `VpnExtension` |
| D3 | Traffic chart (speed, history, beat) | `widgets/traffic.dart`, `traffic_beat.dart` | PARTIAL | `traffic.watch {intervalMs, onlyProxy, changesOnly}` → `Traffic {up,down,totalUp,totalDown}` | S | stream broken (§0.2); 60-sample local buffer exists |
| D4 | Current outbound + exit flag globe | `widgets/current_outbound*.dart`, `exit_flag_globe.dart` | MISSING | `probe.outboundIp {proxy, urls[], timeout, reuse?}` → `OutboundIp {url, body, delay, chains, error?, epoch, version}` | M | exit country flag from probe body |
| D5 | Outbound mode selector (rule/global/direct) | `widgets/outbound_mode.dart` | MISSING | `config.patch {mode}` | S | `TunnelMode` |
| D6 | Profiles widget | `widgets/profiles.dart`, `profile_detail.dart` | PARTIAL | — (local) | S | |
| D7 | Proxy groups widget | `widgets/proxy_groups.dart` | PARTIAL | `proxy.watch` | S | |
| D8 | Connection stats widget | `widgets/connection_stats.dart`, `connections_table.dart` | PARTIAL | `connection.watch` | S | |
| D9 | Intranet IP widget | `widgets/intranet_ip.dart` | MISSING | none (OS: `@ohos.net.connection` interfaces) | S | local IP display |
| D10 | Memory info + trend | `widgets/memory_*.dart` | MISSING | `core.stats {view:"detail"}` | M | sparkline |
| D11 | Usage today widget | `widgets/usage_today.dart` | MISSING | `usage.take/ack` + local store | M | |
| D12 | Service status widget | `widgets/service_status*.dart`, `providers/service_status.dart` | MISSING | `probe.services {proxy, names[], timeout}` → `{items:[ServiceItem{name,status,region,ip,delay,chains,checkedAt,epoch,version}]}` | M | service reachability matrix |
| D13 | Config warnings widget | `widgets/config_warnings_status.dart` | MISSING | `core.lastWarnings` | S | |
| D14 | Tailnet hero / status widget | `widgets/tailnet_hero.dart`, `tailnet_status.dart` | MISSING | `mesh.watch {network:"tailscale"}`, `mesh.status` | M | depends on WS mesh |
| D15 | MITM consent status | `widgets/mitm_consent_status.dart` | MISSING | `mitm.certificate` / `mitm.moduleStatus` | S | |
| D16 | Status card style (classic/bloom) + status settings | `views/dashboard/style.dart`, `status_settings.dart` | MISSING | — (app prefs) | M | |
| D17 | Dashboard edit (widget slots, registry, reorder) | `views/dashboard/edit.dart`, `slot_sheet.dart`, `widget_registry.dart` | MISSING | — | L | configurable grid |
| D18 | Network takeover (system proxy / TUN on desktop) | `widgets/network_takeover.dart` | N/A | — | — | desktop-only |

### Proxies (`lib/views/proxies/*`)

| # | Feature | FlClash file | Port | RPC | Cx | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| X1 | Group tabs + node list + select | `proxies.dart`, `group_tabs.dart`, `list.dart`, `tab.dart` | PARTIAL | `proxy.watch` (ProxyGroups snapshot + ProxyDelta), `proxy.select {group, proxy}` → `{changed}` | S | list empty until P3 fixed |
| X2 | Delay test single node | `views/proxies/*` | HAVE | `delay.test` | — | |
| X3 | Delay test group/all (batch) | `providers/actions/proxies.dart` | MISSING | `delay.run` stream | M | |
| X4 | Delay test settings (URL, timeout, expected) | `views/config/general.dart` (`delayTestTimeout`), `config.patch options` | MISSING | `config.patch {options{testUrl,delayTestTimeout,skipCertVerify,mitmCapture}}` | S | |
| X5 | Proxies style (sort, layout, card type, icon style, hide timeout) | `models/config.dart` `ProxiesStyleProps` | MISSING | — (prefs) | M | |
| X6 | Provider groups in proxies | `views/proxies/providers.dart` | MISSING | `provider.get {name}`, `provider.healthCheck {name}`, `provider.update {name}` | M | |
| X7 | Proxy definition sheet | `proxy.definition {name}` → `{proxy}` | PARTIAL | same | S | API only, no UI |
| X8 | Group unfold / proxy states | `proxy.states` | MISSING | `proxy.states` | S | |

### Profiles (`lib/views/profiles/*`)

| # | Feature | FlClash file | Port | RPC | Cx | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| F1 | Profile list, select/apply, update, delete | `profiles.dart` | HAVE | `config.apply` (whole) | — | `ProfilesView.ets`, `AppStore.ets` |
| F2 | Import from URL | `profiles/add.dart` | HAVE | — (http) | — | |
| F3 | Import from file | `profiles/add.dart` (`addProfileFormFile`) | MISSING | — | S | file picker (`@ohos.file.picker`) |
| F4 | Import from QR scan | `pages/scan.dart`, `scan_overlay.dart` | MISSING | — | S | device: `scanBarcode.startScanForResult`, CAMERA perm |
| F5 | Custom profile builder (proxies, groups, rules, providers, dialers) | `views/profiles/custom/*` (18 files) | MISSING | `validate.proxies`, `validate.filters`, `convert.encodeLinks`, `convert.decodeLinks` | L | writes YAML locally |
| F6 | Subscription userinfo (used/total/expire) | `models/profile.dart` `ProfileInfo` | MISSING | parse `subscription-userinfo` header on fetch | S | |
| F7 | Auto-update + interval | `profiles/edit.dart`, `models/profile.dart` | MISSING | — | M | app-side timer + scheduler |
| F8 | Edit label / URL | `profiles/edit.dart` | MISSING | — | S | |
| F9 | Profile preview | `profiles/preview.dart` | MISSING | `profile.preview {compose:Recipe}` | M | |
| F10 | Profile resources page (added rules, script, proxies, rule providers, filters, icon sets) | `profiles/resources.dart` | MISSING | — | L | hub for per-profile editors |
| F11 | Override + script (extend) | `profiles/extend/*` | MISSING | `config.apply source.compose` (Recipe `script`, `providers`, `patch`) | L | 0.9.7: scripts see downloaded subscription; untrusted inbounds removed after scripts |
| F12 | Rule form + presets | `features/form/rule.dart`, `rule_preset.dart`, `views/config/rules.dart` | MISSING | `rule.list` (targets) | L | target picker from profile groups |
| F13 | YAML / script editor (completion, find panel, relaxed YAML) | `pages/editor*.dart`, `features/editor/*` (9 files) | MISSING | — | L | no Flutter deps; hand-built ArkUI editor |
| F14 | trustInbounds toggle | `models/profile.dart` | MISSING | Recipe/`config.apply` | S | new in 0.9.7 |
| F15 | Share / export profile | `profiles/*` | MISSING | — | S | low |
| F16 | Rule-set inspect / dump / compile | `config/rules.dart`, `providers/actions/*` | MISSING | `ruleSet.dump {profile:{path}, output?}`, `ruleSet.inspect {name, url?}`, `ruleSet.compile {name, url?}` | M | |
| F17 | Geo data update UI | `providers/actions/geo_resource.dart` | PARTIAL | `geo.update {type}` | S | API exists, no UI |
| F18 | Provider side-load UI | `views/config/providers.dart` | MISSING | `provider.sideLoad {name, data}` | M | |

### Rules / Connections / Requests / Logs / Usage

| # | Feature | FlClash file | Port | RPC | Cx | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| C1 | Rule list + search | (no v0.9.7 nav page; `rule.list` used for tracker) | HAVE | `rule.list` → `RuleList {rules:[RuleEntry{type,payload,target}]}` | — | port's 规则 tab is extra vs v0.9.7; port's `parseRules` falls back to `target` ✓ |
| C2 | Live connections list | `views/connection/requests_connections.dart`, `features/connection/*` | PARTIAL | `connection.watch {counters?}` → snapshot `{connections}` + `ConnectionDelta {opened, closed, counters, ended}` | S | stream broken (§0.2) |
| C3 | Close one / all | `connection.close` | HAVE | `connection.close {ids?[u64], all?}` | — | |
| C4 | Connection detail pane (metadata, chains, rule, timing, process, related) | `features/connection/tracker_*.dart`, `detail_tabs.dart` | MISSING | `connection.watch` data + `rule.list` | L | |
| C5 | Connection filters / conditions / facets / sort | `features/connection/connection_filter*.dart`, `connection_conditions.dart` | MISSING | — (client-side) | L | |
| C6 | Requests segments: connections / HTTP / DNS | `views/connection/requests.dart` | MISSING | — | L | |
| C7 | DNS queries view + detail | `features/connection/dns_queries.dart`, `dns_query_detail.dart` | MISSING | `dns.watch`, `dns.query {name, qtype?}` → `DnsQueryResult`, `dns.flushFakeIp` | M | `DnsEntry {id,domain,type,initiator,upstream,cached,answers,rcode,error,delay,time}` |
| C8 | MITM exchanges per connection | `features/connection/mitm_exchanges.dart`, `mitm_exchange_detail.dart`, `mitm_body.dart` | MISSING | `mitm.exchanges {connection}`, `mitm.query {filter, before, limit, since, facets, rateFrom}`, `mitm.exchange {id}`, `mitm.body {id, response}` | M | |
| C9 | Memory detail page | `views/connection/requests_memory.dart` | MISSING | `core.stats {view:"detail"}` | M | |
| C10 | Logs stream + level filter | `views/logs.dart` | PARTIAL | `log.watch {level?, ignoreLogLevel?}` → `LogEntry {level,time,text}` | S | stream broken; port never sends `level`; parses `message` not `text` |
| C11 | Log copy / payload | `views/logs.dart` | MISSING | — | S | |
| C12 | Usage page (day/week/month bars, summary, detail) | `views/usage/*` (6 files), `providers/actions/usage.dart` | MISSING | `usage.take` → `UsageBatch{id,entries[UsageEntry{slot,app,domain,host,node,direct,up,down}]}`, `usage.ack {id}`, `usage.stop` | L | local DB (FlClash uses sqlite via drift) |
| C13 | Reset traffic totals | `traffic.reset` | MISSING | `traffic.reset` | S | |

### Settings / General (`lib/views/config/*`, `views/theme*.dart`, `views/access.dart`, `views/backup_and_restore.dart`)

| # | Feature | FlClash file | Port | RPC | Cx | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| S1 | TUN enable / IPv6 / mixed port | `views/config/tun.dart` | HAVE | `config.patch {tun{enable}, ipv6, mixedPort}` | — | `SettingsView.ets` |
| S2 | General page (userAgent, delayTestTimeout, alwaysFindProcess, port, Hosts, authentication, externalController/secret/cors, trafficUsage, autoCloseConnections, onlyStatisticsProxy, checkCertificate, appendSystemDns, logcat, startup group) | `views/config/general.dart` (+ `overrides.dart`, `port_form.dart`) | MISSING | `config.patch` fields, `config.general` | L | |
| S3 | TUN config page (mtu, strict-route, route-address, route-exclude-address, dns-hijack, udp-timeout, icmp, include/exclude interface/uid/ports, congestion-controller) | `views/config/tun.dart`, `override.dart` | PARTIAL | `config.patch {tun}`; TUN address/mtu/dns stay local and feed `tun.start` | M | |
| S4 | DNS config page (enable, listen, use-hosts, cache, enhanced-mode/fake-ip, nameserver/fallback/policy, hosts, …) | `views/config/dns.dart` | MISSING | profile-level override (Recipe patch) or `config.patch` | L | `DnsOverrideKey` 27 keys |
| S5 | Sniffer config | `views/config/sniffer.dart` | MISSING | profile override | M | 11 keys |
| S6 | NTP config | `views/config/ntp.dart` | MISSING | profile override | S | 6 keys |
| S7 | Hosts override | `views/config/general.dart` (Hosts) | MISSING | profile override | S | |
| S8 | User agents | `views/config/user_agents.dart` | MISSING | prefs | S | |
| S9 | On-demand | `views/config/on_demand.dart` | MISSING | — | S | desktop/iOS concept; low value on phone |
| S10 | Network page (system proxy, bypass, PAC, auth) | `views/config/network.dart` | N/A | — | — | desktop/Android-only |
| S11 | Access control (per-app VPN: accept/reject lists, sort, filters) | `views/access.dart`, `models/config.dart` `AccessControlProps` | MISSING | — | M | device: `VpnConfig.trustedApplications/blockedApplications`, `bundleManager.getAllBundleInfo` + `GET_BUNDLE_INFO` |
| S12 | Backup & restore (local archive + WebDAV, restore options all/profiles) | `views/backup_and_restore.dart`, `common/dav_client.dart` | MISSING | — | L | zip of settings/profiles; WebDAV client to write |
| S13 | Theme page (mode, pureBlack, seed color, colorStyle, nav bar, tab animation, liquid glass, filled icons, font family, text scale) | `views/theme*.dart`, `views/font_family.dart` | MISSING | — | L | |
| S14 | Theme applied at runtime (dark mode, dynamic palette) | `providers/state/theme.dart` | PARTIAL | — | M | stored but static palette used |
| S15 | Language list (7 locales) + complete strings | `l10n/l10n*.dart` (1 400 keys) | PARTIAL | — | L | zh/en stubs only (10 keys); 5 more locales fallback to en |
| S16 | Hotkeys | `views/hotkey.dart` | N/A | — | — | desktop-only |
| S17 | About | `views/about.dart` | PARTIAL | `core.capabilities` (version) | S | |
| S18 | Disclaimer (first-run accept) | `views/disclaimer.dart` | MISSING | — | S | `acceptedDisclaimerVersion` |
| S19 | Developer page | `views/developer.dart` | MISSING | `debug.crash`, `core.releaseMemory` | S | gated by developerMode |
| S20 | Auto launch / silent launch / autoRun / minimize on exit | `views/config/general.dart` | N/A | — | — | no general autostart on HarmonyOS |
| S21 | Check update / update channel | `common/app_update.dart` | MISSING | — | M | GitHub releases API; not core |
| S22 | App icon / splash / launcher shortcuts | `android/...`, `assets/` | PARTIAL | — | S | default icon; 0.9.7 redrew icon + coral shortcuts |

### Tools (`lib/views/tools.dart`)

| # | Feature | FlClash file | Port | RPC | Cx | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| T1 | Tools hub (sections: core → Network/DNS/Access/Tailscale; MITM; settings → Locale/Theme/Backup/General; other → Disclaimer/Developer/About) | `views/tools.dart` | MISSING | — | M | mobile 4th tab |
| T2 | Tailscale / mesh page (enable, hostname, authKey, controlUrl, ephemeral, acceptRoutes, exitNode, exitNodeAllowLanAccess, inbound tcp/udp; login/logout; status; devices; ping) | `views/config/tailscale*.dart`, `providers/tailnet.dart` | MISSING | `mesh.status {network:"tailscale"}`, `mesh.watch {network:"tailscale"}`, `mesh.login {network}`, `mesh.logout {network}`, `mesh.setExitNode {network, exitNode}`, `mesh.ping {network, addr, timeoutMs}` | L | `MeshStatus {network,state,login,name,own,exitNode,peers[MeshPeer]}` |
| T3 | MITM (enable, certificate view/generate/issue/export, hosts, modules list/status/edit/read/fetch, run script, validate, module editor) | `views/config/mitm*.dart`, `features/mitm/module_editor.dart` | MISSING | `mitm.certificate`, `mitm.generateCertificate`, `mitm.issueCertificate {host}`, `mitm.validate {config}`, `mitm.readModule {text, arguments, attachments, language}`, `mitm.moduleStatus`, `mitm.fetchModule {name?}`, `mitm.runScript {name}`, `mitm.query`, `mitm.exchange`, `mitm.body`, `mitm.exchanges` | L | `MitmCertificateInfo {pem,fingerprint,subject,not-before,not-after}` |
| T4 | Icon sets | `views/config/icon_sets.dart` | MISSING | — | M | |
| T5 | Filters (request filters) | `views/config/filters.dart`, `features/form/filter.dart` | MISSING | `validate.filters` | M | |
| T6 | Scripts | `views/config/scripts.dart` | MISSING | — | M | |
| T7 | Rule providers | `views/config/providers.dart` | MISSING | `provider.list/get/update/sideLoad/healthCheck`, `ruleSet.inspect` | M | |
| T8 | IP quality sheet (score, type, labels) | `features/ip_quality/*` (5 files), `common/ip_quality.dart` | MISSING | `probe.outboundIp`, `probe.services` | M | |
| T9 | QR scan page | `pages/scan.dart`, `scan_overlay.dart` | MISSING | — | S | device: ScanKit |
| T10 | Editor page | `pages/editor.dart`, `editor_view.dart`, `editor_find_panel.dart` | MISSING | — | L | same as F13 |
| T11 | Android TV / Quick Settings tile / Android VPN service / iOS | `android/`, `services/` | N/A | — | — | Android/iOS-only |

**Totals** (counted from the table rows by script): HAVE **16**, PARTIAL **22**, MISSING **72**, N/A **5** → 115 rows. Of the 110 non-N/A rows: 16 have, 22 partial, 72 missing.

---

## (b) Ranked workstream list

Order = execution order. WS0 and WS1 are serialized; after them WS2–WS9 run in parallel. Each WS adds new files; shared edits are limited to its own existing view file (rewrite) plus the one-line route manifest entry (owned by the integration thread — see §d).

| Rank | Workstream | Scope (one line) | New files | Shared files it must edit | Est. size |
| --- | --- | --- | --- | --- | --- |
| 0 | **WS0 Core protocol & single-core** (prerequisite, one owner) | Rewrite `JsonRpc`/`ConcordCore` stream layer (`watch()` → `{sub,snapshot}` + `$/event` batches + `$/credit{sub,n}` + `$/cancel` + resync), fix DTO parsing (ProxyGroups/ProxyDelta/ConnectionSnapshot+Delta/Traffic/LogEntry/CoreStats), map `error.data.kind`; single-core: extension owns core & writes `filesDir/concord-session.json` `{socket,token}`, UI uses `connectExternal`; `tun.stop` on destroy; add `AppStore.registerFeature(state)` hook + `SubPages` route manifest + `ConcordCore.request()` as the only extension point for later WS | `services/CoreSession.ets`, `services/models/CoreModels.ets`, `services/state/FeatureState.ets`, `pages/SubPages.ets`, `services/SettingsStore.ets` | `JsonRpc.ets`, `ConcordCore.ets`, `Models.ets`, `AppStore.ets`, `VpnExtension.ets`, `VpnManager.ets`, `EntryAbility.ets`, `Index.ets` | L (~900) |
| 1 | **WS1 Shell, theme, i18n, common UI kit** | Mobile shell = 4 bottom tabs (Dashboard/Proxies/Profiles/Tools) + More sheet (Requests/Resources/Logs/Usage), sub-page stack; ThemeManager (system/light/dark, pureBlack, seed color + palette, colorStyle, textScale, font family) + replace static `color.json` usage; generate full `en` + `zh` string table (1 400 keys from `l10n_en/l10n_zh`) + 5 fallback locales; common components (Card, ListItem, Section, Sheet, Dialog, SegmentedControl, SearchBar, FormRow, SwitchRow) | `services/ThemeManager.ets`, `services/Strings.ets` (or generated resources), `components/common/*.ets`, `components/Shell.ets`, `components/MoreSheet.ets` | `Index.ets`, `AppStore.ets` (theme prefs), `resources/{base,zh_CN,en_US}/element/{string,color}.json`, `AppScope/app.json5` | L (~1 300) |
| 2 | **WS2 Settings & config pages** | General page (all fields of `views/config/general.dart`), TUN/DNS/sniffer/NTP/hosts/user-agents/port override editors on a generic form engine (list/map/selection/nested sheets), full `config.patch` mapping, expanded `AppSettings`, `SettingsView` rewrite | `components/settings/*.ets`, `components/form/*.ets`, `services/ConfigApi.ets`, `services/models/ConfigModels.ets`, `services/state/SettingsState.ets` | `components/SettingsView.ets` (rewrite), `services/SettingsStore.ets` (from WS0) | L (~1 600) |
| 3 | **WS3 Profiles & subscriptions** | Profiles list parity; add via URL/file picker/QR (ScanKit)/custom; userinfo header parse; auto-update timer; edit label/url; preview (`profile.preview {compose:Recipe}`); resources page; override+script via Recipe (`config.apply compose`); `trustInbounds`; `convert.*`; `ruleSet.dump/inspect`; `geo.update` UI; `provider.sideLoad` UI | `components/profiles/*.ets`, `services/ProfileApi.ets`, `services/Recipe.ets`, `services/models/ProfileModels.ets`, `services/state/ProfilesState.ets` | `components/ProfilesView.ets` (rewrite), `module.json5` (CAMERA) | L (~1 800) |
| 4 | **WS4 Proxies, providers, delay** | Proxies page parity (group tabs, list/tab views, sort/filter, card/icon styles, hide timeout), `delay.run` batch stream + delay settings, `proxy.definition` sheet, `proxy.states`, provider groups (`provider.get/update/healthCheck/sideLoad`) | `components/proxies/*.ets`, `services/ProxyApi.ets`, `services/models/ProxyModels.ets`, `services/state/ProxiesState.ets` | `components/ProxiesView.ets` (rewrite) | L (~800) |
| 5 | **WS5 Requests (connections/HTTP/DNS) + logs** | RequestsView with 3 segments; connection list with filters/conditions/facets/sort; detail pane (metadata, chains, rule, timing, related); close actions; DNS segment (`dns.watch`, `dns.query`, `dns.flushFakeIp`); HTTP segment (`mitm.query/exchange/body`, `mitm.exchanges`); memory detail; LogsView rewrite (`log.watch {level}`, `LogEntry.text`, copy) | `components/requests/*.ets`, `services/RequestsApi.ets`, `services/models/RequestsModels.ets`, `services/state/RequestsState.ets` | `components/ConnectionsView.ets`, `components/LogsView.ets` (rewrites) | L (~1 300) |
| 6 | **WS6 Dashboard widgets, usage, IP quality** | Widget registry/slots/edit; status card styles; widgets (traffic, outbound mode, profiles, groups, conn stats, intranet IP, memory, usage today, service status, config warnings, tailnet hero, MITM consent, current outbound exit via `probe.outboundIp`); usage page (`usage.take/ack/stop` + local store); IP quality sheet | `components/dashboard/*.ets`, `components/usage/*.ets`, `services/UsageApi.ets`, `services/ProbeApi.ets`, `services/models/DashboardModels.ets`, `services/state/DashboardState.ets` | `components/DashboardView.ets` (rewrite), `AppStore.ets` (dashboard prefs via registered state) | L (~1 600) |
| 7 | **WS7 MITM** | MITM tools section: enable, certificate (view/generate/issue/export), hosts, modules (list/status/read/fetch/edit), module editor, `mitm.validate`, `mitm.runScript`, `mitm.moduleStatus` | `components/mitm/*.ets`, `services/MitmApi.ets`, `services/models/MitmModels.ets` | (none beyond route manifest) | L (~1 000) |
| 8 | **WS8 Mesh / Tailscale** | Tailscale config form + status page (`mesh.status/watch`), login/logout, devices (`mesh.ping`), exit node (`mesh.setExitNode`), inbound tcp/udp → `tailscaleInbound` in `config.apply`/`config.patch` | `components/mesh/*.ets`, `services/MeshApi.ets`, `services/models/MeshModels.ets` | `services/ConfigApi.ets` (WS2) for `tailscaleInbound` | M (~550) |
| 9 | **WS9 Tools hub, theme page, backup/restore, access control, about/disclaimer/developer** | Tools page sections; Theme page; BackupRestore (local archive + WebDAV, restore options); Access control page (bundleManager + `trustedApplications`/`blockedApplications` via VpnExtension hook); About; Disclaimer; Developer; app icon | `components/tools/*.ets`, `components/theme/*.ets`, `components/access/*.ets`, `services/BackupApi.ets`, `services/AccessPolicy.ets`, `services/AppList.ets` | `module.json5` (`GET_BUNDLE_INFO`), `VpnExtension.ets` hook (owned by WS0), `AppScope/app.json5` | L (~1 000) |

Optional split: WS3 into **3a** profile data/subscription (M) and **3b** editor + custom profile builder + rule form (L) if one engineer is overloaded — F5/F11/F12/F13 are the biggest single chunk in the plan (FlClash: 9 editor files + 18 custom-profile files + 15 form files).

Integration order: WS0 → WS1 → (WS2 ∥ WS4 ∥ WS5 ∥ WS6) → WS3 (needs WS2 form engine + WS1) → (WS7 ∥ WS8 ∥ WS9). WS7/WS8/WS9 depend only on WS0/WS1.

### UI parity section

- **Theme**: ThemeManager with `themeMode` (system/light/dark), `pureBlack`, `primaryColor`/`primaryColors` seed → generated light/dark palette (`colorStyle`: vivid/soft/monochrome), `textScale`, `fontFamily`; desktop-only items (`liquidGlass`, `sidebarBlur`, `tabAnimation` desktop) dropped on phone. ArkUI: use `@StorageLink`/`AppStorage` for palette, or `resources/dark/element/color.json` for system dark + in-code palette for seeded colors (HarmonyOS resource colors can't be changed at runtime). Must apply to every component via semantic color names (`$r('app.color.*')` or theme object) — WS1 defines the contract.
- **Dark mode**: `resources/dark/element/color.json` for system-following; runtime override via theme object.
- **Strings**: 1 400 keys; generate `zh` + `en` from FlClash's `l10n_zh.dart`/`l10n_en.dart` (they are getters returning literal strings/ICU-ish placeholders — needs a small converter script; `appLocalizations.x(args)` → `S.x(args)`); es/fr/ja/ko/ru optional (fallback en). Keep `string.json` for manifest strings only (app_name etc.), UI strings in `Strings.ets` maps keyed by FlClash key names.
- **Navigation**: phone: bottom 4 tabs + More sheet as above; sub-pages push onto a `NavigationStack` (or custom stack) with `SubPages` manifest. Requests/Resources/Logs/Usage reachable from More. Rules list (port-only) folds into the connection detail/rule table (WS5) or stays as an extra entry in More.
- **Dialogs/sheets**: FlClash uses bottom sheets that snap between heights (`prism_ui`), `ListItem.options` selection sheets, `FormPage` sheets. WS1 provides `AppSheet`, `SelectionSheet`, `ConfirmDialog`, `AppDialog`; WS2's form engine reuses them.

### Architecture fix for single-core

Today `EntryAbility` (`AppStore.init`) and `VpnExtension.onCreate` each call `ConcordCore.startLocal(filesDir)` → two cores over one `filesDir` (two listeners, two configs; FlClash/concord docs warn two cores on one home fight over MITM files and config state). Target:
1. Only `FlClashVpnExtension` starts the core (`startLocal`) and owns `config.apply`/`engine.start`/`tun.start`.
2. Extension writes `{socketPath, token}` to `filesDir/concord-session.json` (chmod 600) after `listenStart`; removes it in `onDestroy`.
3. `EntryAbility`/`AppStore.init` reads that file: if present → `ConcordCore.connectExternal(path, token, filesDir)`; else shows "VPN off" and waits (poll or `Want` callback on extension start/stop).
4. UI must not call `config.apply`/`engine.start` directly; it sends apply requests to the extension via the same RPC (the extension's core is the only one). `VpnManager.start()` triggers extension; extension applies the persisted selected profile before/after `tun.start`.
5. Teardown: `tun.stop` → `engine.stop` → `conn.destroy()` → `listenStop`.
6. Single-core also makes `$/credit` bookkeeping simpler: one session owner per client; `connectExternal` must re-subscribe on reconnect.

---

## (c) Top risks / unknowns

1. **Stream layer is broken today (P3)** — all live data (proxies, connections, logs, traffic) depends on `$/event` + `$/credit`. Until WS0 lands, no other WS can verify against a real core. Static-only verification (no device) means the first device run is the real test.
2. **No device/emulator** (`hdc list targets` → `[Empty]`). Everything is compile-verified only: VPN permission dialog, LocalSocket dial, HMAC handshake against the real core, TUN fd adoption, protect callbacks, per-app VPN, ScanKit, bundleManager. Signing needs the user's Huawei account in DevEco (`build-profile.json5` signing config not committed).
3. **Concord pin vs main drift** — main (`7305c41`, 50 ahead, incl. v0.1.1) removed `config.compose`, `profile.preview`, `profile.clearEffect`, changed `engine.start` params, added EasyTier/TrustTunnel. Stay on `75f4014`; if the core is bumped later, the preview/recipe path and `engine.start` call need rework. The port's README (line 80) still says `config.apply`/`connection.close`/`delay.test`/`tun.start` mismatch — that text predates `342c6a8` and is stale.
4. **Recipe / compose semantics (P15)** are the hardest core-side piece: JSON-pointer patch ops (`replace/merge/delete/fill/prepend/append`, conditions `is`/`is-not`), `script`, `providers`, `host-effects`, `inbounds`, `system`. FlClash 0.9.7 also says untrusted inbounds are removed after scripts. Getting this wrong silently changes routing. Needs careful port of `lib/common/recipe.dart` + `sourceRecipeOf`.
5. **ArkTS strictness** — no untyped object literals, no `any`, struct/render limits; the YAML editor (F13), dashboard grid (D17) and custom profile builder (F5) are large hand-built UIs with no Flutter/prism_ui. Budget for splitting into sub-components.
6. **i18n generation** — 1 400 getters × 2 languages; placeholders/plurals need conversion; resource size. Do it mechanically in WS1 with a script and check compile.
7. **Usage storage** — FlClash uses a local SQLite (drift) DB for usage history; HarmonyOS port needs `relationalStore` or JSON files; `usage.take/ack` semantics: ack by batch id, `usage.stop` ends recording, one recording per core (survives session end).
8. **Per-app VPN** — feasible per SDK (`trustedApplications`/`blockedApplications`, `GET_BUNDLE_INFO` normal level), but `bundleManager.getAllBundleInfo` may still be gated at runtime; needs device test. App list UI needs icons (bundleManager icon resource → pixel map).
9. **VPN extension lifecycle** — HarmonyOS may kill the extension process when VPN is off; UI-only core (no VPN) path must still work for rule editing/preview. Single-core design must handle "no extension running" (fallback: UI starts its own core only when VPN is not active, and stops it before VPN starts).
10. **Auto-update / check-update** — background scheduling on HarmonyOS is restricted (WorkScheduler/background tasks); may only run in-app (on open / foreground timer). Low confidence without device.
11. **WebDAV backup** — needs a zip writer (no third-party package assumed); HarmonyOS has `@ohos.zlib` (compress) — verify availability in SDK; local export/import via file picker is the safe baseline.
12. **Existing RPC mismatches to re-check after WS0** (all static): `decodeLinks` param `links`→`lines`; `core.stats` fields; `log.watch` `text` field + `level` param; `proxy.watch` snapshot shape; `traffic` `totalUp/totalDown` (no `ts`); `connection.watch` delta shape `{opened, closed, counters, ended}` (port looks for `host`/`destinationIP`/`closed`); `connection.close` ids are u64 numbers — port parses connection `id` as string then `Number()`; ids > 2^53 would lose precision (concord ids are u64 counters, practically small, but use string→BigInt care).

---

## (d) Shared-file conflict map

Files that >1 workstream would want to edit, and the rule that prevents conflicts:

| Shared file | Would-be editors | Rule / owner |
| --- | --- | --- |
| `entry/src/main/ets/services/JsonRpc.ets` | WS0 only | WS0 owns. Nobody else edits. |
| `entry/src/main/ets/services/ConcordCore.ets` | WS0, WS2, WS3, WS4, WS5, WS6, WS7, WS8 | **WS0 owns**; adds `request()` (exists) and nothing else. All later WS call `ConcordCore.get().request(method, params)` from their own `services/XxxApi.ets` — **no edits to ConcordCore.ets**. |
| `entry/src/main/ets/services/Models.ets` | WS0..WS9 | **WS0 owns** existing DTOs; each WS puts new DTOs in `services/models/<Area>Models.ets`. |
| `entry/src/main/ets/services/AppStore.ets` | WS0, WS1, WS2, WS3, WS6 | **WS0 owns**; adds `registerFeature(state)` hook. WS1 theme prefs → `services/SettingsStore.ets`; WS2 owns `SettingsStore.ets` afterwards. WS3 profiles state → `services/state/ProfilesState.ets`; WS6 → `DashboardState.ets`. |
| `entry/src/main/ets/pages/Index.ets` | WS1 (nav shell), all (routes) | **WS1 owns**. Other WS deliver a component; **integration thread** appends the import + route entry in `pages/SubPages.ets` (one line per WS; append-only at the end to avoid adjacent-line conflicts). |
| `entry/src/main/ets/pages/SubPages.ets` (new) | integration thread only | Created by WS0; edited only by the lead/integration thread when merging each WS. |
| `entry/src/main/ets/components/DashboardView.ets` | WS6 | WS6 rewrites. |
| `entry/src/main/ets/components/ProxiesView.ets` | WS4 | WS4 rewrites. |
| `entry/src/main/ets/components/ProfilesView.ets` | WS3 | WS3 rewrites. |
| `entry/src/main/ets/components/RulesView.ets` | WS5 (or retired) | WS5 owns; fold into connection detail or keep as More entry. |
| `entry/src/main/ets/components/ConnectionsView.ets` | WS5 | WS5 rewrites (into `components/requests/*`). |
| `entry/src/main/ets/components/LogsView.ets` | WS5 | WS5 rewrites. |
| `entry/src/main/ets/components/SettingsView.ets` | WS2 | WS2 rewrites. |
| `entry/src/main/ets/vpnextension/VpnExtension.ets` | WS0, WS9 | **WS0 owns** (single-core, tun.stop); WS9 adds only `services/AccessPolicy.ets` + a hook WS0 provides (`VpnPolicy` read in `buildConfig`). |
| `entry/src/main/ets/services/VpnManager.ets` | WS0 | WS0 owns. |
| `entry/src/main/ets/entryability/EntryAbility.ets` | WS0 | WS0 owns. |
| `entry/src/main/resources/{base,zh_CN,en_US}/element/string.json` | WS1, others | **WS1 owns**; UI strings live in `services/Strings.ets` (per-WS files can hold their own area's keys, or WS1 generates all 1 400 up front so others never edit strings). |
| `entry/src/main/resources/base/element/color.json` (+ `dark/`) | WS1 | WS1 owns; others use WS1's semantic names only. |
| `entry/src/main/module.json5` | WS0 (permissions), WS3 (CAMERA), WS9 (GET_BUNDLE_INFO) | **Integration thread** applies permission lines at merge; WSs list required permissions in their report. |
| `AppScope/app.json5` | WS1, WS9 | WS1 owns label/icon; WS9 proposes icon asset only. |
| `entry/src/main/ets/services/SettingsStore.ets` (new) | WS0 creates, WS2 owns | WS2 owns after WS0's skeleton. |

**Integration thread** (recommended: the lead thread `my6hxny02tg87vktlih`, or a dedicated "integrator") owns: `pages/SubPages.ets`, `Index.ets` route wiring, `module.json5` permissions, and the final `bash scripts/build-hap.sh` after each merge. It should land WS0 first as a standalone commit (no UI changes beyond `AppStore`/`EntryAbility`/`VpnExtension`), then WS1, then merge WS2–WS9 PRs.

---

## (e) What cannot be done on this Mac

- No HarmonyOS device or emulator (`hdc list targets` → `[Empty]`); no emulator image installed. Everything runtime-level is compile-only: VPN permission prompt, `VpnExtensionAbility` start/stop, LocalSocket dial, HMAC handshake against the real core, TUN fd adoption, `protectProcessNet`, per-fd protect callback, core worker threads.
- Signing/install: requires the user's Huawei account + DevEco signing config (`build-profile.json5` signingConfigs, not committed); HAP output is `entry-default-unsigned.hap`.
- Device-only APIs can only be compile-checked: QR scan (`@kit.ScanKit` / `scanBarcode.startScanForResult`), app list (`bundleManager.getAllBundleInfo` + `GET_BUNDLE_INFO`), per-app VPN (`trustedApplications`/`blockedApplications`), notifications, file picker, `relationalStore`, background scheduling for auto-update.
- No Flutter toolchain / Dart here; FlClash is a reference only (its UI widgets come from `prism_ui`, not portable to ArkUI).
- Runtime verification of the protocol fixes (streams, credit, single-core) is blocked until a signed build runs on a device; mitigation is to keep parsers tolerant and add an in-app diagnostics page (WS0/WS9) that shows raw `core.hello`/`core.capabilities`/watch snapshot sizes.

---

## Appendix A — Port RPC coverage vs concord pin (80 methods)

Implemented and called: `core.hello`, `core.init`, `core.capabilities`, `core.stats` (wrong fields), `engine.start`, `engine.stop`, `engine.state` (unary), `config.general`, `config.apply` (whole), `config.patch` (3 fields), `config.decrypt`, `profile.preview` (wrong param), `profile.clearEffect`, `proxy.watch` (wrong parsing), `proxy.select`, `proxy.definition`, `delay.test`, `rule.list`, `connection.watch` (wrong parsing), `connection.close`, `log.watch` (wrong parsing + no level), `traffic.watch` (wrong parsing), `dns.clearCache`, `network.reset`, `geo.update`, `provider.list`, `provider.update`, `convert.decodeLinks` (wrong param), `tun.start` (called in extension).

In pin schema, not called by port: `core.setPressure`, `core.lastWarnings`, `debug.crash`, `config.compose`, `config.validate`, `profile.inspect`, `proxy.groups`, `proxy.states`, `delay.run`, `validate.proxies`, `validate.filters`, `convert.subscription`, `convert.encodeLinks`, `provider.get`, `provider.sideLoad`, `provider.healthCheck`, `ruleSet.dump`, `ruleSet.compile`, `ruleSet.inspect`, `traffic.reset`, `usage.take`, `usage.ack`, `usage.stop`, `network.update`, `dns.flushFakeIp`, `dns.query`, `dns.watch`, `route.watch`, `events.watch`, `tun.stop`, `mesh.status`, `mesh.watch`, `mesh.setExitNode`, `mesh.logout`, `mesh.login`, `mesh.ping`, `probe.outboundIp`, `probe.services`, `mitm.certificate`, `mitm.generateCertificate`, `mitm.validate`, `mitm.readModule`, `mitm.moduleStatus`, `mitm.fetchModule`, `mitm.issueCertificate`, `mitm.runScript`, `mitm.exchanges`, `mitm.query`, `mitm.exchange`, `mitm.body`.

## Appendix B — Concord pin → main delta that matters

- Removed methods: `config.compose`, `profile.preview`, `profile.clearEffect`.
- Changed: `engine.start` params `Empty` → `EngineStartParams {systemProxy?}`; `ApplySource.whole` gains `sha256`; `config.patch` gains `hostCredential`, `options` (pin already has them; main keeps).
- New engine features in main: EasyTier (`easytier-abi`, `easytier-host`), TrustTunnel nodes/listeners, HTTP/2+HTTP/3 CONNECT tunnels, naive over h2/h3, rquickjs 0.15 for MITM scripts, `easytier` in engine lifecycle. None are in v0.9.7 FlClash's API usage.
- Latest concord tag: `v0.1.1` (`01235aa`), ancestor of main `7305c41`; pin `75f4014` predates v0.1.1.
