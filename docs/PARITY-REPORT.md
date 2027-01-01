> Historical record for v0.9.7. For v0.9.8-pre.1+2 and Concord `c6d556a`, see [migration notes](MIGRATION-0.9.8.md). Old pins, patches and device results below belong to the original audit.

# FlClash v0.9.7 → HarmonyOS NEXT — parity audit report

Auditor: REV (thread #20) · Date: 2026-12-28 · Repo: /Users/siiloo/Documents/flclash_hos · main @ `ea688d0`
Method: read-only audit of `entry/src/main/ets`, cross-checked against FlClash v0.9.7 (`/tmp/flclash_v097`) and the
concord pin schema (`/tmp/parity/concord_pin/schema/api.json`, pin `75f4014`). Device/emulator: none (`hdc` has no
targets), so everything below is static + compile-level evidence only; nothing was run on a phone.

Status legend: **IMPLEMENTED** = feature exists and the code was read; **SIMPLIFIED** = exists but narrower than
FlClash (note says what); **MISSING** = absent or not reachable; **WRONG** = present but calls the core wrongly.


> **Round 2 re-audit (main @ `869d628`, fixes fix/a–fix/d merged): see the section at the end — totals there are
> IMPLEMENTED 102 · SIMPLIFIED 8 · MISSING 0 · WRONG 0 · N/A 5.** The Round 1 per-row table below is kept unchanged as the audit trail.

## (a) Totals

| Verdict | Rows |
| --- | --- |
| IMPLEMENTED | **93** |
| SIMPLIFIED | **13** |
| MISSING | **3** |
| WRONG | **1** |
| N/A (excluded) | 5 |
| **Total rows** | **115** (110 non-N/A) |

Baseline (docs/PARITY-PLAN.md §a, pre-work): HAVE 16 / PARTIAL 22 / MISSING 72 / N/A 5.

## Per-row verdict (all 115 rows)

### Protocol / core (P1–P25)

| # | Feature | Verdict | Evidence (main) | Note |
| --- | --- | --- | --- | --- |
| P1 | IPC handshake HMAC + u32le frames | IMPLEMENTED | `services/JsonRpc.ets` `hmacSha256`/`frameBytes`, handshake in `JsonRpcClient`; `tools/protocol_check.mjs` 43/43 | matches `crates/ipc/src/auth.rs` order (16B nonce → 48B reply → 32B MAC) |
| P2 | hello + init | IMPLEMENTED | `services/ConcordCore.ets:483` `afterHandshake` (`core.hello`, `core.init` only when state `created`); protocol_check | |
| P3 | streams `$/event` + `$/credit` + `$/cancel` + resync | IMPLEMENTED | `ConcordCore.ets:706` `onNotification`, `:714` `onWatchEvent`, `:748` `handleResync`, `:566` `snapshot`; `CoreModels.ets:267` `CreditLedger` (refill at 2 = FlClash `_initialCredit ~/ 2`), `WATCH_INITIAL_CREDIT` 4 | was the plan's #1 risk; ledger/resync semantics match `core_watch.dart` |
| P4 | error kinds (`error.data.kind`) | IMPLEMENTED | `CoreModels.ets:44` `parseRpcError` reads `data.kind`; `RpcError.kind` | |
| P5 | capabilities | IMPLEMENTED | `ConcordCore.ets:1038` `capabilities()`; `AboutPage.ets:104` core pill | |
| P6 | core stats | IMPLEMENTED | `CoreModels.ets:1128` `parseCoreStats` (rss/process/geo/mitm/scripts/connections/dns/rules/sharedIdleBytes/tailscale/tun/runtime) — field names checked against schema | old `memoryBytes` alias retained only for compat |
| P7 | last warnings | IMPLEMENTED | `ConcordCore.ets:1047`, `AppStore.lastWarnings`, `WidgetCards2.ets:603` `ConfigWarningsCard` | `subject` parsed as `String(obj)` → see defect D-5 |
| P8 | release memory / pressure / crash | SIMPLIFIED | `components/tools/DeveloperPage.ets:114` `debug.crash`, `:124` `core.releaseMemory` | `core.setPressure` never called (no UI/memory-pressure hook) |
| P9 | engine start/stop/state | IMPLEMENTED | `ConcordCore.ets:1004` `engineStart`, `:1013` `engineStop`, `:1023` `engineState` | |
| P10 | engine state watch | IMPLEMENTED | `ConcordCore.ets:766` `watchEngineState`; `AppStore.ets:586` subscribes | |
| P11 | single-core wiring | IMPLEMENTED | `AppStore.ets:245/301` `syncCoreOwner`/`connectExternal`, `VpnExtension.ets:140` `startLocal(..., publishSession=true)`, `EntryAbility.ets:13` role `'ui'` | compile-only; runtime unverified (no device) |
| P12 | TUN hand-off | IMPLEMENTED | `VpnExtension.ets:225` `native.adoptFd` → `:239` `core.tunStart`; `cleanup()` → `core.tunStop` | |
| P13 | general state | IMPLEMENTED | `CoreModels.ets:1320` `parseGeneralState` — all 30 keys of the pin `GeneralState` | |
| P14 | apply profile (whole) | IMPLEMENTED | `ConcordCore.ets:1081` `applyConfig` (`source.whole {path,selection,options,tailscaleInbound}`) | |
| P15 | apply Recipe (compose) | IMPLEMENTED | `services/Recipe.ets` (Recipe/PatchEntry/PatchCondition/`sourceRecipeOf`/`toJson` mirrors `common/recipe.dart`), `ConcordCore.ets:1094` `applyCompose`, `IntegrationHooks.ets` OverrideState→RecipeHooks | runtime semantics (JSON-pointer patch, script, inbounds stripping) unverified on device |
| P16 | config patch (full) | IMPLEMENTED | `services/ConfigApi.ets:34`, `SettingsState.ets:148` `patch`, `ConfigModels.ets` `tunPatchOf`/`corsPatchOf`; fields used: tun.enable/device/autoRoute, allowLan, externalController, secret, externalControllerCors, authentication, findProcessMode, mixedPort, mode, unifiedDelay, tcpConcurrent, ipv6 | `bindAddress`/`lanAllowedIps`/`lanDisallowedIps`/`logLevel`/`skipAuthPrefixes` never sent (not in FlClash v0.9.7 UI either) |
| P17 | config validate | IMPLEMENTED | `ProfileApi.ets:338` `validateProfile`; `ProfileResourcesPage.ets:110` | |
| P18 | config decrypt | IMPLEMENTED | `ConcordCore.ets:1132` `decryptConfig` | API wrapper only, no UI (same as plan note); not used for age profiles — see gaps |
| P19 | profile inspect | IMPLEMENTED | `ProfileApi.ets:331` `inspectProfile`; `ProfilePreviewPage.ets:298` | |
| P20 | profile preview | IMPLEMENTED | `ProfileApi.ets:321` `previewProfile` sends `{compose: Recipe.toJson(), document?}` | |
| P21 | profile clearEffect | **WRONG** | `ConcordCore.ets:1146` sends `{profileId: <string>}` | schema `ClearEffectParams.profileId` is int64; no callers (dead wrapper) — defect D-3 |
| P22 | convert subscription / links | IMPLEMENTED | `ProfileApi.ets:346/356/365` (`convert.subscription {profile}`, `encodeLinks {proxies}`, `decodeLinks {lines}`) | `lines` param correct now |
| P23 | rule list | IMPLEMENTED | `RequestsApi.ets:107` `ruleList`; `RequestsState.ets:354` detail lookup | |
| P24 | delay test single | IMPLEMENTED | `ProxyApi.ets:126` `delayTest`; `ProxiesState.ets:548` | |
| P25 | delay run (batch stream) | IMPLEMENTED | `ConcordCore.ets:912` `watchDelayRun` via the generic stream layer; `ProxiesState.ets:617` `startDelayRun`; `parseDelayRunEvent` | |

### Dashboard (D1–D17; D18 N/A)

| # | Feature | Verdict | Evidence | Note |
| --- | --- | --- | --- | --- |
| D1 | Status card | IMPLEMENTED | `components/dashboard/WidgetCards.ets:23` `StatusCard`; `DashboardView.ets:119` | |
| D2 | Connect / disconnect button | IMPLEMENTED | `StatusCard.toggle()` → `VpnManager.start/stop` | |
| D3 | Traffic chart | IMPLEMENTED | `WidgetCards.ets:315` `TrafficCard` (60-sample history, speed, totals, reset) | |
| D4 | Current outbound + exit flag globe | SIMPLIFIED | `StatusCard` exit area (`WidgetCards.ets:186-215`, `DashboardState.ets:399` `refreshOutbound` via `probe.outboundIp`); `flagEmoji` | flag shown as emoji + chain/delay/country, no `exit_flag_globe`/`status_backdrop` art (FlClash `current_outbound_exit.dart` 641 lines) |
| D5 | Outbound mode selector | IMPLEMENTED | `WidgetCards.ets:463` `OutboundModeCard` → `config.patch {mode}` | |
| D6 | Profiles widget | IMPLEMENTED | `WidgetCards.ets:553` `ProfilesCard` | |
| D7 | Proxy groups widget | IMPLEMENTED | `WidgetCards.ets:654` `ProxyGroupsCard` | |
| D8 | Connection stats widget | IMPLEMENTED | `WidgetCards2.ets:32` `ConnectionStatsCard` | |
| D9 | Intranet IP widget | IMPLEMENTED | `WidgetCards2.ets:134` `IntranetIpCard`; `DashboardState.ets:534` local interfaces | |
| D10 | Memory info + trend | IMPLEMENTED | `WidgetCards2.ets:201` `MemoryCard`; `probe`/`core.stats {view:'detail'}` | |
| D11 | Usage today widget | IMPLEMENTED | `WidgetCards2.ets:379` `UsageTodayCard`; `UsageBridge` | |
| D12 | Service status widget | IMPLEMENTED | `WidgetCards2.ets:482` `ServiceStatusCard`; `ProbeApi.services` (`names: []` = every check, per core `services.rs` `selected()`) | |
| D13 | Config warnings widget | IMPLEMENTED | `WidgetCards2.ets:603` `ConfigWarningsCard` | |
| D14 | Tailnet hero / status | IMPLEMENTED | `WidgetCards2.ets:682` `TailnetCard`; `MeshState` mesh.watch/status | |
| D15 | MITM consent status | IMPLEMENTED | `WidgetCards2.ets:805` `MitmCard` (mitm.certificate / moduleStatus) | |
| D16 | Status card style + status settings | IMPLEMENTED | `StatusCard.cardStyle`, `DashboardEditPage.ets:390` `StatusSettingsSheet`, `DashboardState` prefs | |
| D17 | Dashboard edit | IMPLEMENTED | `DashboardEditPage.ets` (move/remove/add/reset), `DashboardModels.ets:62` `DASHBOARD_WIDGETS` (13) | |
| D18 | Network takeover (desktop) | N/A | — | desktop-only |

### Proxies (X1–X8)

| # | Feature | Verdict | Evidence | Note |
| --- | --- | --- | --- | --- |
| X1 | Group tabs + node list + select | IMPLEMENTED | `ProxiesView.ets`, `proxies/ProxiesTabView.ets`, `ProxiesListView.ets`, `ProxyCard.ets`; `ProxiesState.select` → `proxy.select {group,proxy}` | list fed by shared `proxy.watch` stream (P3) |
| X2 | Delay test single node | IMPLEMENTED | `ProxiesState.ets:548` `delayTest` | |
| X3 | Delay test group/all | IMPLEMENTED | `ProxiesState.ets:617-660` `startDelayRun`/`onDelayRunEvent` | |
| X4 | Delay test settings | IMPLEMENTED | `SettingsState.delayTestTimeout` (GeneralPage), `ProxiesState.delaySettings()` reads timeout + `general.test-url` override + group expectedStatus | no separate global "expected" pref (FlClash has none either) |
| X5 | Proxies style | IMPLEMENTED | `ProxiesState.ets:53-58` prefs (type/sortType/layout/iconStyle/cardType/hideTimeoutProxies); `proxies/ProxiesSheets.ets` `ProxiesStyleSheet` | |
| X6 | Provider groups in proxies | IMPLEMENTED | `proxies/ProxiesSheets.ets` `ProvidersSheet` + `ProvidersPanel.ets` (`provider.list/get/update/healthCheck/sideLoad`); `ProvidersPage.ets` | route `proxies_providers` registered but no UI links to it (sheet is the entry point) |
| X7 | Proxy definition sheet | IMPLEMENTED | `ProxyDefinitionSheet` (long-press) → `proxy.definition {name}` | |
| X8 | Group unfold / proxy states | IMPLEMENTED | `ProxiesListView.ets:71/173` unfold; `CoreModels.ets:1637` `parseProxyStates` (history) | `extra` (per-URL health) ignored — not shown by FlClash v0.9.7 either |

### Profiles (F1–F18)

| # | Feature | Verdict | Evidence | Note |
| --- | --- | --- | --- | --- |
| F1 | Profile list, select/apply, update, delete | IMPLEMENTED | `ProfilesView.ets`, `ProfilesState.ets`, `ProfileCard.ets` | |
| F2 | Import from URL | IMPLEMENTED | `AddProfileSheet.ets`, `ProfilesState.importFromUrl` | |
| F3 | Import from file | IMPLEMENTED | `ProfileApi.ets:205+` `picker.DocumentViewPicker`; `ProfilesState.importFromFile` | device path, compile-only |
| F4 | Import from QR scan | IMPLEMENTED | `ProfileApi.ets:280` `scanBarcode.startScanForResult` (CAMERA); `importFromQr` | device path, compile-only |
| F5 | Custom profile builder | SIMPLIFIED | `components/customprofile/CustomProfilePage.ets` (proxies/groups/rules/providers/dialers/link import/validate/encode/YAML preview/save), `EditorApi.ets` | **save always appends a new profile instead of updating the edited one** (D-1); no icon/override editors, no dialer loop detection |
| F6 | Subscription userinfo | IMPLEMENTED | `ProfileModels.ets` `SubscriptionInfo` (header parse), `ProfileApi.fetchSubscription` | shown on `ProfileCard` |
| F7 | Auto-update + interval | IMPLEMENTED | `ProfilesState.ets:679` setAutoUpdate, `:732-763` foreground scheduler | in-app timer only (no OS background task) |
| F8 | Edit label / URL | IMPLEMENTED | `profiles/ProfileEditPage.ets` | |
| F9 | Profile preview | IMPLEMENTED | `profiles/ProfilePreviewPage.ets` → `profile.preview {compose: Recipe}` | |
| F10 | Profile resources page | SIMPLIFIED | `profiles/ProfileResourcesPage.ets` (+ `resources` route override): added rules, script, proxies, inline rule-provider list, filters, geo update, validate, dump, convert | **icon sets row opens unregistered route `icon_sets`** (`:250`, "coming soon") → T4 |
| F11 | Override + script (extend) | IMPLEMENTED | `profiles/ProfileExtendPage.ets` (bound script file, providers file, trustInbounds, Recipe JSON, Apply now → `config.apply compose`); `ProfilesState.applyProfile` → `ProfileApi.applyProfileWithRecipe` with `unsupported` fallback | script is a picked local file (no scripts library — T6); `default` override bucket not merged (D-4) |
| F12 | Rule form + presets | IMPLEMENTED | `components/editor/RuleFormPage.ets` (33 actions, targets from groups/`rule.list`, 7 presets, payload checks) | |
| F13 | YAML / script editor | SIMPLIFIED | `components/editor/EditorPage.ets`: monospace TextArea, line numbers, undo/redo, find/replace, read-only | no syntax highlighting, completion, relaxed-YAML checks (header lists) |
| F14 | trustInbounds toggle | IMPLEMENTED | `ProfileEditPage.ets:152`, `ProfileExtendPage.ets:206`; `Recipe.ets:275` `sourceRecipeOf` (`inbounds=false` for url unless trusted) | |
| F15 | Share / export profile | **MISSING** | — | no export/share action in `OptionsSheet.ets`/`ProfileCard.ets` |
| F16 | Rule-set inspect / dump / compile | SIMPLIFIED | `ProfileApi.ets:379/394/406` (`ruleSet.dump`, `.inspect`, `.compile`); `ProfileResourcesPage.ets` dump + inspect | `ruleSet.compile` wrapper exists, no UI calls it |
| F17 | Geo data update UI | IMPLEMENTED | `ProfileResourcesPage.ets` `doGeo` → `geo.update {type}` MMDB/ASN/GEOSITE | |
| F18 | Provider side-load UI | IMPLEMENTED | `ProfileResourcesPage.ets` inline `provider.sideLoad {name,data}` (textarea) | |

### Requests / Connections / Logs / Usage (C1–C13)

| # | Feature | Verdict | Evidence | Note |
| --- | --- | --- | --- | --- |
| C1 | Rule list + search | IMPLEMENTED | `RequestsApi.ets:107` `ruleList` → `RequestsState.ruleList` (connection detail); legacy `RulesView.ets` exists but is unreachable | legacy view has hard-coded Chinese strings (D-6) |
| C2 | Live connections list | IMPLEMENTED | `components/requests/RequestsView.ets` (Connections segment), `RequestsState.ets` run log (open + closed + counters), `connection.watch` via stream layer | |
| C3 | Close one / all | IMPLEMENTED | `RequestsApi.ets:96/103` (`ids`, `all`); row close + close-all | |
| C4 | Connection detail pane | IMPLEMENTED | `requests/ConnectionDetail.ets` (metadata, chains, rule, timing, process, related, per-connection HTTP) | |
| C5 | Connection filters / conditions / facets / sort | SIMPLIFIED | `RequestsModels.ets:190` `ConnFilter` {status, query, host, process, rule, chain, sort} + facets in `RequestsState.ets` | single-value facets + free text; FlClash's multi-condition builder (`connection_conditions.dart`, saved filters) not ported |
| C6 | Requests segments: connections / HTTP / DNS | IMPLEMENTED | `RequestsView.ets:49-51` + `SegmentedControl` | |
| C7 | DNS queries view + detail | IMPLEMENTED | `RequestsState.watchDns` (`dns.watch`), `requests/DnsDetail.ets` (`dns.query {name, qtype}`), flush fake-ip + clear cache | |
| C8 | MITM exchanges per connection | IMPLEMENTED | `requests/ExchangeDetail.ets`, `RequestsApi.mitmQuery/mitmExchange/mitmExchanges/mitmBody` | |
| C9 | Memory detail page | IMPLEMENTED | `requests/MemoryDetailPage.ets` (`core.stats {view:'detail'}`) | |
| C10 | Logs stream + level filter | IMPLEMENTED | `components/LogsView.ets` (`log.watch {level, ignoreLogLevel}`), `RequestsApi.watchLogs` | |
| C11 | Log copy / payload | IMPLEMENTED | `LogsView.ets` expand + `copyLine`/pasteboard | |
| C12 | Usage page | IMPLEMENTED | `components/usage/UsagePage.ets` (day/week/month bars, summary, dimension chips, search), `UsageState.ets` local store, `UsageApi` usage.take/ack/stop | weekday labels hard-coded zh (D-7) |
| C13 | Reset traffic totals | IMPLEMENTED | `DashboardState.ets:577` `resetTraffic` → `traffic.reset`; `TrafficCard.reset` | |

### Settings / app-level (S1–S22; S10/S16/S20 N/A)

| # | Feature | Verdict | Evidence | Note |
| --- | --- | --- | --- | --- |
| S1 | TUN enable / IPv6 / mixed port | IMPLEMENTED | `settings/TunPage.ets`, `GeneralPage.ets`, `PortPage.ets`, `SettingsState.patch` | |
| S2 | General page | IMPLEMENTED | `settings/GeneralPage.ets` — every row of FlClash `views/config/general.dart`: userAgent(route), delayTestTimeout, alwaysFindProcess, port, Hosts, authentication/account/password, externalController(+secret/cors), trafficUsage, autoCloseConnections, onlyStatisticsProxy, checkCertificate, appendSystemDns, logcat, autoRun, onDemand | platform-less rows are explicit `local` prefs |
| S3 | TUN config page | IMPLEMENTED | `settings/TunPage.ets` (config.patch tun, read-only config.general TUN, local TUN params), `settings/OverridePage.ets` (`tun_override`, 14 keys) | |
| S4 | DNS config page | IMPLEMENTED | route `dns` → `OverridePage(section='dns')`, 31 keys (`ConfigModels.ets`) | free-form list editors (FlClash validates per key) |
| S5 | Sniffer config | IMPLEMENTED | route `sniffer` → `OverridePage(section='sniffer')`, 11 keys | |
| S6 | NTP config | IMPLEMENTED | route `ntp` → `OverridePage(section='ntp')`, 6 keys | |
| S7 | Hosts override | IMPLEMENTED | `settings/HostsPage.ets` | |
| S8 | User agents | IMPLEMENTED | `settings/UserAgentsPage.ets` (`/global-ua` Recipe patch) | |
| S9 | On-demand | SIMPLIFIED | `settings/OnDemandPage.ets` | local-only toggle, explicitly unsupported (`VpnExtensionAbility` has no on-demand trigger) |
| S10 | Network page (desktop) | N/A | — | |
| S11 | Access control (per-app VPN) | SIMPLIFIED | `components/access/AccessPage.ets`, `services/AccessPolicy.ets` (`vpnPolicy()` → `trustedApplications`/`blockedApplications`), `VpnExtension.ets:99-128`; `services/AppList.ets` | installed-app list needs `ENTERPRISE_GET_INSTALLED_BUNDLE_LIST` (SDK-verified gated) → manual bundle-name entry fallback, initials avatars instead of app icons |
| S12 | Backup & restore | IMPLEMENTED | `services/BackupApi.ets` (zlib zip + `@ohos.file.picker` + WebDAV OPTIONS/MKCOL/PUT/GET/PROPFIND), `components/tools/BackupPage.ets`, restore option all/profiles | prefs reload after restore needs app restart (documented) |
| S13 | Theme page | SIMPLIFIED | `components/ThemePage.ets`: preview, mode, pureBlack, seed palette, colorStyle, nav bar style, tab animation, font family, text scale | `liquidGlass`, `sidebarBlur`, `filledPrefixIcons` stored but not shown (desktop/Flutter-only per header) |
| S14 | Theme applied at runtime | IMPLEMENTED | `services/ThemeManager.ets` (`buildThemeColors`, `AppStorage 'theme'`, system dark listener, locale switch) | |
| S15 | Language list + strings | IMPLEMENTED | 7 locales × 1 566 keys (`services/l10n/*`), `Strings.ets`, `components/LanguagePage.ets` | verified: `Keys.ets` 1 566 keys, 0 missing in l10n tables |
| S16 | Hotkeys | N/A | — | desktop-only |
| S17 | About | IMPLEMENTED | `components/tools/AboutPage.ets` (version, core pill from `core.capabilities`, 5× logo developer unlock, update channel, links) | |
| S18 | Disclaimer (first-run accept) | **MISSING** | `components/tools/DisclaimerPage.ets`, `services/DisclaimerStore.ets:27` `needsConsent()` | **first-run gate never wired** — `pages/Index.ets`/`Shell.ets` never consult `needsConsent()`; page only reachable from Tools row with `requireConsent=false` (D-2) |
| S19 | Developer page | IMPLEMENTED | `components/tools/DeveloperPage.ets` (`debug.crash`, `core.releaseMemory`, reset disclaimer, gated by developerMode) | `core.setPressure` absent (P8) |
| S20 | Auto launch / silent / minimize | N/A | — | no equivalent on HarmonyOS |
| S21 | Check update / channel | IMPLEMENTED | `services/UpdateApi.ets` (GitHub releases, semver compare), `components/tools/CheckUpdatePage.ets` | shows release + opens browser; no in-app download (store-managed) |
| S22 | App icon / splash / shortcuts | SIMPLIFIED | `entry/src/main/resources/base/media/app_icon.png` (1024², redrawn v0.9.7 mark via `tools/gen_app_icon.swift`), window background | no launcher shortcuts |

### Tools / misc (T1–T10; T11 N/A)

| # | Feature | Verdict | Evidence | Note |
| --- | --- | --- | --- | --- |
| T1 | Tools hub | IMPLEMENTED | `components/ToolsView.ets` (core group, settings group, other group, More pill → `MoreSheet.ets` Requests/Resources/Logs/Usage); Shell tab 4 = ToolsView | adds rows TUN/DNS/Sniffer/NTP/Hosts/User-Agent/Check-update (harmless extras vs v0.9.7) |
| T2 | Tailscale / mesh page | IMPLEMENTED | `mesh/TailscalePage.ets`, `mesh/TailscaleStatusPanel.ets` (status, login/logout, devices, exit node, ping), `MeshApi.ets`, `MeshState.ets`, `MeshModels.ets` `tailscaleInbound` | |
| T3 | MITM | IMPLEMENTED | `components/mitm/MitmPage.ets`, `MitmModuleEditorPage.ets`, `MitmExchangesPage.ets`, `services/MitmApi.ets`, `state/MitmState.ets` (all 12 mitm.* methods + compose apply of `/mitm`) | no trust-store check (`mitmTrustReady`); `options.mitmTrustedCa` not sent — same as FlClash on platforms without a trust store |
| T4 | Icon sets | **MISSING** | `ProfileResourcesPage.ets:250` opens `icon_sets`; no route/page/provider registered | degrades to "service coming soon" |
| T5 | Filters (request filters) | IMPLEMENTED | `components/editor/FilterFormPage.ets` (`validate.filters`), route `filter_form` | |
| T6 | Scripts | SIMPLIFIED | per-profile script path (`ProfileExtendPage.ets:186-200`, `ProfileMeta.scriptPath`) | no script library page (FlClash `views/config/scripts.dart`: list/add URL/local/reorder/delete) |
| T7 | Rule providers | IMPLEMENTED | `ProfileResourcesPage.ets` inline `provider.list` + inspect/dump/sideLoad; `ProvidersPanel.ets` | |
| T8 | IP quality sheet | IMPLEMENTED | `components/dashboard/IpQualityPage.ets`, `ProbeApi.lookupIpQuality` (6 sources, two waves, scoring per `common/ip_quality.dart`) | |
| T9 | QR scan page | IMPLEMENTED | ScanKit via `ProfileApi.scanQr` used from `AddProfileSheet` (in-place, no separate page) | |
| T10 | Editor page | SIMPLIFIED | same as F13 (`EditorPage.ets`) | |
| T11 | Android TV / QS tile / Android VPN / iOS | N/A | — | Android/iOS-only |

## (b) Remaining gaps to reach full parity (ranked by user impact)

| Rank | Gap | Impact | Fix (file-level) | Est. |
| --- | --- | --- | --- | --- |
| 1 | **Custom-profile save/edit is broken**: saving always creates a new profile; "Add custom" also creates an empty stub; "Edit" on a custom profile ignores the id | profile list gets duplicates/empty "Custom" entries; edits don't round-trip | `components/editor/register.ets` pass `arg.param` → `CustomProfilePage({profileId})`; `CustomProfilePage.saveProfile` (`:696`): when `profileId !== ''` write YAML back with `ProfileApi.writeProfileFile` + rename (`ProfilesState`), else `ProfilesState.addProfile`; load draft from the profile's YAML on open (`ProfilesState.readProfileText`); `ProfilesView.onAddAction` ADD_CUSTOM must not pre-create a stub unless it is the one being edited | M |
| 2 | **First-run disclaimer gate not wired** (S18) | first launch never asks for consent; compliance/parity | `pages/Index.ets` (or `Shell.aboutToAppear`): if `DisclaimerStore.needsConsent()` show `DisclaimerPage({requireConsent:true, onExit, onAccepted})` over the shell; call `DisclaimerStore.accept(DISCLAIMER_VERSION)` in `onAccepted` | S |
| 3 | **Icon sets page missing** (T4) | Resources → Icon sets row dead-ends | add `components/profiles/IconSetsPage.ets` + register route `icon_sets` in `components/profiles/register.ets`; model `IconSet {name, url, type}`, add via URL/file, persist in `ProfilesState`/meta; inject into recipe `providers`/patch if the core supports icon sets | M–L |
| 4 | Script library missing (T6) | can't keep/reuse scripts or use URL scripts like FlClash | add `components/profiles/ScriptsPage.ets` + route; extend `ProfileMeta` with a script list (id/name/url/path) and a picker in `ProfileExtendPage`; `sourceRecipeOf` writes the chosen script path | M |
| 5 | Connection filter conditions (C5) | power-user filtering weaker than FlClash | extend `ConnFilter` with a condition list (field, op, value) + `filterConnRecords` AND-OR evaluation; condition editor `Sheet` in `RequestsView`/`RequestsState`; saved preset list in prefs | M |
| 6 | Editor lacks syntax highlighting / completion / relaxed-YAML (F13/T10) | editing large YAML is plain text | add token colouring via `Text` spans (ArkUI `RichEditor`/`StyledString`) for yaml/js/json; relaxed-YAML validation before save (via `config.validate` on temp file) | L |
| 7 | Theme page hides `liquidGlass` / `sidebarBlur` / `filledPrefixIcons` (S13) | 3 knobs not visible | add the 3 rows to `ThemePage.ets` (desktop-only ones can show a disabled state) and wire `filledPrefixIcons` to `Glyph` | S |
| 8 | `ruleSet.compile` has no UI (F16) | compile-from-URL/name unavailable | add a Compile action in `ProfileResourcesPage` provider row calling `ruleSetCompile(name)` (wrapper exists `ProfileApi.ets:406`) | S |
| 9 | Profile export/share missing (F15) | can't export a profile file | add "export" to `ProfilesView` OptionsSheet: copy profile file via `picker.DocumentViewPicker.save` (or `@ohos.share`) | S |
| 10 | WS2 `'default'` override bucket is never merged into a profile recipe | overrides set while no profile is selected are silently ignored | `services/IntegrationHooks.ets` `overridePatchEntries(profileId)`: also read `OverrideState.get().valuesOf(OVERRIDE_DEFAULT_PROFILE)` (or make `getOverridePatch` merge default + profile) | S |
| 11 | Age-encrypted subscription (`config.decrypt`) unused | `.age` subscriptions can't be added | add `ageSecretKey` to profile meta/edit page; in `ProfilesState.import…`/`applyProfile` call `ConcordCore.decryptConfig(path,key)` then `writeProfileFile` before validate/apply (FlClash `controller.validateProfile`) | S |
| 12 | Per-app VPN app picker: manual bundle names only (S11) | no installed-app list/icons | needs `ohos.permission.ENTERPRISE_GET_INSTALLED_BUNDLE_LIST` ACL in signing profile; otherwise keep manual entry + document | S (ACL) |
| 13 | `network.update` never sent on network/DNS change | core keeps stale resolver info after Wi-Fi↔cellular | `AppStore`/`EntryAbility` subscribe `@ohos.net.connection` default-net change and call `network.update {dnsServers?, interfaceChanged:true}` | S–M |
| 14 | `route.watch` / `events.watch` not subscribed | route stamps / core events not consumed (FlClash uses them for status/route UI) | `ConcordCore.watchRoute/watchEvents` exist and parse; subscribe in `AppStore` and surface in dashboard status card | S |
| 15 | `core.setPressure` unused (P8) | memory-pressure handling missing | call from a memory-pressure callback or DeveloperPage control | S |
| 16 | Exit globe / status backdrop art (D4) | visual only | optional: draw a simple Canvas globe or drop the flag emoji for a country chip | S–M |
| 17 | `mitmTrustReady` trust check absent (T3) | user must self-verify CA install | HarmonyOS has no public user-CA trust query (FlClash returns notInstalled on iOS too); keep the install hint; optionally send `options.mitmTrustedCa` if a fingerprint is provided by the user | S |
| 18 | Legacy dead views (`RulesView`, `ToolsPlaceholder`, `SettingsView`) still compiled/routed | dead code w/ hard-coded Chinese, old colour tokens | delete `components/RulesView.ets`, `ToolsPlaceholder.ets`, `SettingsView.ets` + their `SubPageBuilders.ets` rows (`requests`/`resources`/`usage` built-ins still overridden) | S |

## (c) Defects found

| ID | Sev | Where | What |
| --- | --- | --- | --- |
| D-1 | **High** | `components/editor/register.ets:35-45`, `components/customprofile/CustomProfilePage.ets:696-710`, `services/EditorApi.ets:469-490` (`addProfileFromContent` at `:485`), `components/ProfilesView.ets:164/198-202`, `services/state/ProfilesState.ets:549-555` | Custom-profile builder never binds to a profile: builder ignores `SubPageArg.param`; `saveProfile()` calls `EditorApi.saveCustomProfile` → `AppStore.addProfileFromContent` → new UUID every time. "Add custom" pre-creates an empty `Custom` stub (`addCustomProfile`), then saving adds a second profile; "Edit custom" on an existing custom profile opens a blank draft and saving appends a duplicate, leaving the original untouched. |
| D-2 | **High** | `pages/Index.ets:11-22`, `components/Shell.ets:63-72` (`aboutToAppear` never checks consent), `services/DisclaimerStore.ets:27-29`, `components/tools/register.ets:59-61` | First-run disclaimer gate is not wired: nothing checks `DisclaimerStore.needsConsent()`; the disclaimer route builds `DisclaimerPage()` with `requireConsent` default `false`. First launch goes straight to Dashboard (FlClash requires accepting the disclaimer). |
| D-3 | Low | `services/ConcordCore.ets:1146-1148` | `clearProfileEffect(profileId: string)` sends `profileId` as a JSON string; concord pin schema `ClearEffectParams.profileId` is `int64`. No caller today (dead API wrapper), so no runtime effect yet. |
| D-4 | Med | `services/state/OverrideState.ets:182-184`, `services/IntegrationHooks.ets:101-120`, `services/ProfileApi.ets:459-470` | Override edits made while no profile is selected are stored under the `'default'` bucket (`normalizeProfileId('')`), but `overridePatchEntries(profileId)`/`buildRecipeForProfile` only read the selected profile's id; the `default` bucket is never merged → those overrides never reach a recipe. (Tools → General/DNS/… opened without a selected profile hits this.) |
| D-5 | Low | `services/models/CoreModels.ets:1618` | `parseWarnings` stores `subject` (schema: object `{kind,name}` or null) as `String(raw['subject'])` → `"[object Object]"`. Not shown by `ConfigWarningsCard`, but the parsed model is wrong for any future consumer. |
| D-6 | Low | `components/RulesView.ets:52,58,…`, `components/ToolsPlaceholder.ets`, `components/SettingsView.ets`; `components/SubPageBuilders.ets:79,82` | Legacy screens still compiled and registered (`rules`, `settings`) but unreachable from the live shell (`ToolsView` replaced `ToolsPlaceholder`; `'general'` resolves before `'settings'`). `RulesView` has hard-coded Chinese strings and old colour tokens; dead code risk. |
| D-7 | Low | `components/usage/UsagePage.ets:189` | Week view weekday labels are hard-coded Chinese `['一'…'日']` for every locale. Use localized short weekday names (Strings). |
| D-8 | Low | `components/settings/register.ets:127,129,130` | Routes `dns`, `ntp`, `hosts` pass raw keys as `titleKey` (`'dns'`, `'ntp'`, `'hosts'`), which are not in the 1 566-key table (verified against `services/l10n/*`), so `Strings.t` falls back to the key and the sub-page title bar shows lowercase `dns` / `ntp` / `hosts` (FlClash shows `DNS`, `NTP`, `Hosts`). |
| D-9 | Low | `components/proxies/register.ets:20-27` | Route `proxies_providers` → `ProvidersPage` is registered but nothing pushes it (providers are reached via the in-page `ProvidersSheet`); extra dead route. |

No RPC parameter-shape mismatch was found in any **used** call path. Spot-checked against `/tmp/parity/concord_pin/schema/api.json`:
`config.apply` (whole + compose incl. `tailscaleInbound`), `config.patch`, `config.validate`, `config.decrypt`, `profile.preview/compose`,
`profile.inspect`, `convert.subscription/encodeLinks/decodeLinks(lines)`, `ruleSet.dump/inspect/compile`, `geo.update`, `provider.list/get/update/sideLoad/healthCheck`,
`proxy.select/definition/states/groups`, `delay.test`, `delay.run`, `validate.proxies`, `validate.filters`, `rule.list`, `core.stats {view}`, `core.lastWarnings`,
`traffic.watch/reset`, `usage.take/ack/stop`, `connection.close {ids,all}`, `dns.query {name,qtype}`, `dns.flushFakeIp`, `mitm.*` (all 12), `mesh.status/login/logout/setExitNode/ping`,
`probe.outboundIp {proxy,urls,timeout,reuse?}`, `probe.services {proxy,names,timeout}`, `log.watch {level,ignoreLogLevel}` — all match. The only mismatch is D-3 (`profile.clearEffect`).

## (d) Verification (run by REV on main @ ea688d0, 2026-12-28)

```
$ bash scripts/build-hap.sh            # after `hvigorw clean` (clean compile, CompileArkTS executed)
  ...
  > hvigor Finished :entry:default@CompileArkTS... (executed)
  > hvigor BUILD SUCCESSFUL in 9 s 585 ms
  > 33 tasks in total: 32 executed, 1 up-to-date
  >> HAP: /Users/siiloo/Documents/flclash_hos/entry/build/default/outputs/default/entry-default-unsigned.hap
  -rw-r--r--  1 siiloo  staff  42095167 ... entry-default-unsigned.hap      # 40.1 MiB
  EXIT=0
  (warnings only: ArkTS WARN in BackupApi.ets:151/206/222 "Function may throw exceptions"; no signingConfig)

$ node tools/protocol_check.mjs
  protocol_check: 43 checks passed, 0 failed

$ node tools/proxy_check.mjs
  proxy_check: 16 checks passed

$ node tools/ws5_requests_check.mjs
  ws5 requests_check: 39/39 passed, 0 failed

$ ls tools/   -> gen_app_icon.swift  gen_icons.py  gen_l10n.py  protocol_check.mjs  proxy_check.mjs  ws5_requests_check.mjs
  (no other check scripts exist)
```

Wiring checks (static):
- `pages/SubPages.ets` imports + calls `registerWs2Pages … registerWs9Pages` → all 9 register modules found; 49 `registerRoute` calls total.
- `Shell.ets` renders `ToolsView(this.toolsParams())` on the `tools` tab; `MoreSheet` routes (`requests`, `resources`, `logs`, `usage`) and every `ToolsView` row id (`general`, `tun`, `dns`, `sniffer`, `ntp`, `hosts`, `user_agents`, `access`, `tailscale`, `mitm`, `language`, `theme`, `backup`, `disclaimer`, `developer`, `about`, `check_update`) resolve to a registered route. Only route referenced by UI and not registered: `icon_sets` (T4). `registerBuiltInPages()` runs before `registerAppSubPages()`, so WS overrides win (`requests`, `resources`, `usage`).
- `module.json5` permissions: INTERNET, GET_NETWORK_INFO, KEEP_BACKGROUND_RUNNING, CAMERA (reason + usedScene), GET_BUNDLE_INFO — all present. Note: `MANAGE_VPN` is NOT requested — API 26 `@ohos.net.vpnExtension` has no `@permission` on `startVpnExtensionAbility`/`createVpnConnection` and a working VPN app on the same device (MeshRoute) requests none; requesting it (`system_basic`) forced an ACL in the signing profile and blocked install (9568289). `READ_PASTEBOARD` (`system_basic`/ACL) is no longer requested — clipboard import goes through the ArkUI `PasteButton` security component (one-time pasteboard read grant on tap); `ENTERPRISE_GET_INSTALLED_BUNDLE_LIST` is not requested (S11 fallback).
- `VpnExtension.ets` applies the selected profile via `ProfilesState.ensure().applySelectedForCore()` (recipe-aware with whole-file fallback), builds `VpnConfig` with `AccessPolicy.get().vpnPolicy()` (`trustedApplications` XOR `blockedApplications`), calls `installIntegrationHooks()` (`OverrideState` → `RecipeHooks.setOverrideProvider`), `tun.start`/`tun.stop`, `engine.start/stop`, `core.stop()` + process exit. `EntryAbility.onCreate` also calls `installIntegrationHooks()`.
- `CoreModels.ets` MitmStats `captureBytes`/`bodyBytes` are `Budget {used, limit}` per schema; `MemoryDetailPage` `budgetText` renders them; `scripts` budgets too.

What was NOT checked: nothing was run on a device/emulator (no target), so VPN lifecycle, handshake against the real core, TUN fd adoption, ScanKit, picker, clipboard, bundleManager, WebDAV and per-app VPN are compile-only. RPC shape checks are by reading builders against the pin schema, not by executing requests. File picker/QR paths and the WebDAV client were read at header/wrapper level, not line-by-line.

## Verdict

**Not yet "complete parity".** 93/110 non-N/A rows are implemented outright; 13 are simplified and 3 missing, plus one wrong (unused) wrapper (`profile.clearEffect`, P21).
The core-protocol rewrite, shell, all major pages and the full workstream feature set are wired and compile clean; the remaining
distance is 2 real functional defects (D-1 custom-profile save/edit, D-2 first-run disclaimer gate), one missing feature surface
(icon sets T4), and a set of smaller simplifications (editor highlighting, scripts library, connection conditions, theme knobs,
profile export, ruleSet.compile UI, default override bucket).
Shortest path to call it "parity": fix D-1 (M) and D-2 (S), add the `icon_sets` page (M–L), then clear ranks 4–10 of §b (each S–M),
then do one real-device pass (all protocol-level behaviour is still unverified at runtime).

---

# Round 2 re-audit — main @ `869d628`

Auditor: REV (thread #20) · Date: 2026-12-28 · main @ `869d628` (merges `b37e928` fix/a, `0bae71a` fix/b, `9d15031` fix/c, `869d628` fix/d).
Method: read the diffs of `ea688d0..869d628`, re-read the touched code, clean rebuild + all check scripts. Still no device (static/compile only).

## Round 2 totals (115 rows; 110 non-N/A)

| Verdict | Round 1 | Round 2 |
| --- | --- | --- |
| IMPLEMENTED | 93 | **102** |
| SIMPLIFIED | 13 | **8** |
| MISSING | 3 | **0** |
| WRONG | 1 | **0** |
| N/A | 5 | 5 |

Remaining SIMPLIFIED rows (8): P8 (pressure wrapper only), D4 (exit-flag globe art), F13 + T10 (editor highlight preview, no completion), S9 (on-demand local stub), S11 (per-app app picker manual entry), S22 (launcher shortcuts), T4 (icon-set icons not rendered).

## Round 2 per-row verdict changes (touched rows)

| # | Feature | R1 → R2 | Evidence on `869d628` | Note |
| --- | --- | --- | --- | --- |
| P8 | Release memory / pressure / crash | SIMPLIFIED → SIMPLIFIED | `AppStore.ets:804` `sendPressure` wrapper; `DeveloperPage.ets:114/124` | wrapper only; no public HarmonyOS memory-pressure callback, so no caller |
| P21 | profile.clearEffect | WRONG → **IMPLEMENTED** | `ConcordCore.ets:1147` `clearProfileEffect(profileId: number)` → `{profileId}` int64 per schema | still API-only (no UI), as before |
| C5 | Connection filters / conditions / facets / sort | SIMPLIFIED → **IMPLEMENTED** | `RequestsModels.ets:203-231` `ConnCondition`/`ConnFilterPreset`, `filterConnRecords` (AND across fields / OR within a field, negated ops); `RequestsState.ets:283` add/remove/clear conditions, `:312-345` presets file `requests_filters.json`; `RequestsView.ets` (+383 lines) condition sheet | ws5 check grew 39 → 56 checks incl. conditions/presets |
| D4 | Current outbound + exit flag globe | SIMPLIFIED → SIMPLIFIED | unchanged (`StatusCard` + `flagEmoji`) | still no globe art |
| F5 | Custom profile builder | SIMPLIFIED → **IMPLEMENTED** | `editor/register.ets:35` passes `arg.param`; `CustomProfilePage.ets:125-160` loads the profile's YAML into the draft, `:748-771` edit → `ProfilesState.writeProfileContent:645` (same path, rename, re-apply if selected), new → `createCustomProfile:668` (exactly one profile); `ProfilesView.ets:228` ADD_CUSTOM no longer creates a stub | D-1 fixed. Residual: read-back uses the minimal YAML subset parser `EditorApi.parseProfileYaml:399` (builder-generated YAML round-trips by code reading; hand-edited anchors/flow maps may parse partially — untested) |
| F10 | Profile resources page | SIMPLIFIED → **IMPLEMENTED** | `ProfileResourcesPage.ets` icon-sets row → `icon_sets` (registered), script row → `scripts` (registered) | hub rows all live now |
| F13 | YAML / script editor | SIMPLIFIED → SIMPLIFIED | `EditorSyntax.ets` (946 lines) `tokenize`, `looksLikeClashConfig`, `lintYamlText`, `jsonErrorMessage`; `EditorPage.ets:84` `highlightMode`, `:365` `runConfigValidate` (config.validate on `filesDir/editor_validate.yaml`), Validate button; `tools/editor_syntax_check.mjs` 62/62 | improved: read-only highlighted preview toggle + validate; **still no in-place highlight while typing, no completion, no tree-sitter** |
| F15 | Share / export profile | MISSING → **IMPLEMENTED** | `ProfilesView.ets:158-187` export option → `saveTextFile` (DocumentViewPicker.save), clipboard-path fallback | |
| F16 | Rule-set inspect / dump / compile | SIMPLIFIED → **IMPLEMENTED** | `ProfileResourcesPage.ets:191` `doProviderCompile` → `ruleSetCompile(name)` + compile button in the provider row | |
| S13 | Theme page | SIMPLIFIED → **IMPLEMENTED** | `ThemePage.ets:223-252` liquidGlass, sidebarBlur (shown disabled — desktop-only in FlClash), filledPrefixIcons; `Glyph.ets:27` applies `filledPrefixIcons` to list-row icons | |
| S18 | Disclaimer (first-run accept) | MISSING → **IMPLEMENTED** | `Shell.ets:108-109` `refreshConsent()`, `:387-400` gate renders `DisclaimerPage({requireConsent:true, onExit: terminateSelf, onAccepted})` and never mounts the shell until accepted; `DisclaimerPage.ets:86-91` `confirmAgree` → `DisclaimerStore.accept()` + `onAccepted()`; normal route is read-only (`tools/register.ets:60`) | D-2 fixed |
| T4 | Icon sets | MISSING → SIMPLIFIED | `IconSetsPage.ets` (375 lines) + route `icon_sets` (`profiles/register.ets:65`); add from URL / paste / file, list, rename, sync, delete; stored in `profiles_meta.json` (device-only — core has no icon-set concept) | page works, but icon sets are **not consumed** for group/node icon display: `GroupInfo.icon` is parsed (`CoreModels.ets:538`) and never rendered (see remaining gap 1) |
| T6 | Scripts | SIMPLIFIED → **IMPLEMENTED** | `ScriptsPage.ets` (443 lines) + route `scripts`; `ProfilesState.ets:914+` script library (URL/local/scratch, edit via EditorSession, sync, reorder, delete); `ProfileMeta.scriptId`, `resolvedScriptPath` → `RecipeOptions.scriptPath` (`ProfilesState.ets:336`) | |
| T10 | Editor page | SIMPLIFIED → SIMPLIFIED | same as F13 | |

Also fixed (no row of their own): **D-3** `clearProfileEffect` int64; **D-4 / gap 10** default override bucket merged first, then the profile bucket (`IntegrationHooks.ets:109` `overridePatchEntries`); **gap 11** age-encrypted profiles: `ProfilesState.ensureDecrypted:686` (`config.decrypt`), called before apply (`:366`), import (`:406/:492`), auto-update (`:739`), validate/preview (`ProfileResourcesPage.ets:114`, `ProfilePreviewPage.ets:66`), key field in `ProfileEditPage.ets:134`; **gap 13** default-network monitor `AppStore.startNetworkMonitor:669` (`@ohos.net.connection` events, debounced) → `sendNetworkUpdate:777` `network.update {dnsServers?, interfaceChanged}`; **gap 14** `watchRoute()` / `watchEvents(true,true)` subscribed (`AppStore.ets:647/652`); **gap 15** see P8; **D-5** `WarningInfo.subject: WarningSubject|null` + `parseWarningSubject`; **D-6** `RulesView.ets` / `ToolsPlaceholder.ets` / `SettingsView.ets` deleted, `SubPageBuilders.ets` drops `settings`/`rules`, `ToolsView` row is `['general']`; **D-7** `UsagePage.ets:29` `shortWeekdays(locale)`; **D-8** route titles `DNS` / `NTP` / `Hosts` (`settings/register.ets:129-132`).

## Remaining gaps (Round 2, ranked)

| Rank | Gap | Where / fix | Est. |
| --- | --- | --- | --- |
| 1 | Icon sets stored but never used: proxy group/node icons from icon sets are not displayed (`GroupInfo.icon` parsed `CoreModels.ets:538`, not rendered; `ProfilesState.iconSets` unused by `ProxiesTabView`/`ProxiesListView`/`ProxyCard`) | resolve `g.icon`/node names against `ProfilesState.iconSets`, download + cache icon image, render in `components/proxies/*` | M |
| 2 | Editor (F13/T10): highlight is a read-only preview toggle, no completion, no tree-sitter, no in-place highlighting | bed in `EditorSyntax.tokenize` into an editable highlighted view (RichEditor/StyledString cannot edit); completion popup from Clash schema | M–L |
| 3 | Per-app VPN app picker: manual bundle names only (S11) | needs `ohos.permission.ENTERPRISE_GET_INSTALLED_BUNDLE_LIST` ACL in the signing profile; otherwise keep manual entry and document | S |
| 4 | `core.setPressure` wrapper exists but nothing calls it (P8) | trigger from a foreground memory statistic (e.g. `@ohos.hidebug` RSS threshold in the UI core) or a Developer button | S |
| 5 | Exit-flag globe art / status backdrop (D4) | optional Canvas globe or keep emoji flag | S–M |
| 6 | S9 On-demand: local-only toggle (platform has no on-demand VPN trigger) | document as platform limitation | — |
| 7 | S22 launcher shortcuts absent | platform extra; optional `shortcuts_config` | S |
| 8 | Residual: route `proxies_providers` registered but nothing pushes it (D-9, Low); `CustomProfilePage` read-back via minimal YAML subset parser (untested against hand-written YAML); duplicate `/global-ua` replace can appear from default + profile buckets (same value — harmless) | — | S |
| 9 | **No device run yet** — every protocol-level claim (handshake, `$/event`/`$/credit`, `config.apply compose`, `tun.start` fd, ScanKit, picker, WebDAV, per-app VPN, `network.update` events) is still compile-only | one smoke pass on a signed build | — |

## Defects

| ID | R1 sev | Status on `869d628` |
| --- | --- | --- |
| D-1 | High | **Fixed** — `editor/register.ets:35`, `CustomProfilePage.ets:125-160/748-771`, `ProfilesState.ets:633-679`, `ProfilesView.ets:228` |
| D-2 | High | **Fixed** — `Shell.ets:108-109/387-400`, `DisclaimerPage.ets:86-91` |
| D-3 | Low | **Fixed** — `ConcordCore.ets:1147` |
| D-4 | Med | **Fixed** — `IntegrationHooks.ets:109-145` |
| D-5 | Low | **Fixed** — `CoreModels.ets:1603-1620` |
| D-6 | Low | **Fixed** — files deleted, `SubPageBuilders.ets` / `ToolsView.ets` updated |
| D-7 | Low | **Fixed** — `UsagePage.ets:29` |
| D-8 | Low | **Fixed** — `settings/register.ets:129-132` |
| D-9 | Low | **Open** — `proxies_providers` route still registered (`components/proxies/register.ets`) with no UI push (providers sheet is the entry point); harmless dead route |

New defects found in Round 2: **none**. Observations (not defects): `Shell` consent check runs after `ThemeManager.init` in `bootTheme()`, so if the host context is not ready the shell can render for the ≤250 ms retry window before the gate appears (cosmetic); `overridePatchEntries` can emit `/global-ua` twice with the same value (harmless, last wins).

## Round 2 verification (REV, 2026-12-28)

```
$ hvigorw clean --no-daemon ; bash scripts/build-hap.sh
  > hvigor Finished :entry:default@CompileArkTS... after 8 s 369 ms
  > hvigor BUILD SUCCESSFUL in 9 s 869 ms
  > 33 tasks in total: 32 executed, 1 up-to-date
  >> HAP: entry/build/default/outputs/default/entry-default-unsigned.hap  (42,554,641 bytes / 40.6 MiB)
  EXIT=0   (warnings only: ArkTS WARN BackupApi.ets "may throw"; no signingConfig)

$ node tools/protocol_check.mjs        -> protocol_check: 43 checks passed, 0 failed
$ node tools/proxy_check.mjs           -> proxy_check: 16 checks passed
$ node tools/ws5_requests_check.mjs    -> ws5 requests_check: 56/56 passed, 0 failed   (was 39)
$ node tools/editor_syntax_check.mjs   -> editor_syntax_check: 62/62 passed, OK       (new script)
```

Wiring (static): `registerWs3Pages()` now also registers `icon_sets` and `scripts`; `ProfileResourcesPage` opens both; the three legacy components are gone and no route/file references them as registered routes; RPC builders unchanged except `profile.clearEffect` now numeric (schema-verified).

## Round 2 verdict

All **110 non-N/A rows are now IMPLEMENTED (102) or SIMPLIFIED (8); zero MISSING, zero WRONG**. The Round 1 high/medium
defects and all the cheap gaps are closed in code, the tree builds clean from a clean compile, and all four check scripts pass.
What remains is (1) one real feature gap — icon-set icons are not applied to the proxy list (T4 display) — (2) the editor still
lacks in-place highlighting/completion, (3) the platform-bound simplifications (per-app app list, on-demand, shortcuts,
setPressure trigger, exit globe art), and (4) the fact that **nothing has been run on a device**: parity is complete at the
code/compile level, not yet runtime-verified. Shortest path: one signed device smoke pass (VPN start → handshake → recipe apply →
streams → proxies/requests/logs), then icon display + editor completion.

---

# Round 3 note — main @ `d9545a0` (FIX-E: proxy-group icon rendering)

Auditor: REV · Date: 2026-12-28 · main @ `d9545a0` (`de76e87` feat(proxies): render proxy-group icons). No device (static/compile only).

**Row change: T4 SIMPLIFIED → IMPLEMENTED.** `GroupInfo.icon` is now resolved and rendered:
- `services/IconResolver.ets` (503 lines) `resolveIcon(src, sets)` — http(s) URL, `data:image/…;base64` URI, `name:<icon>` / `set:<icon>` / `set:<set>/<icon>` / `@<set>/<icon>` icon-set references (compact-name scoring, set `{name}` URL templates), bundled `ic_*` media (case/punctuation-insensitive), emoji glyph, else `none`; `groupMonogram(name)` fallback; `lookupIconInSets`/`compactIconName` mirror FlClash `matchIconNames`/`CommonTargetIcon`/`GroupMonogram`.
- `components/proxies/GroupIcon.ets` — `filled` / `plain` / `hidden` icon styles, remote `onError` → monogram, subscribes to `AppStore` so icon-set changes (add/sync/remove in `IconSetsPage`) re-resolve the icon in place.
- Wired into `ProxiesListView.ets:126` (list group headers), `ProxiesTabView.ets:159` (tab-view group header), `WidgetCards.ets:723` (`ProxyGroupsCard` on the dashboard) — the same three places FlClash v0.9.7 renders `_GroupIcon`/`CommonTargetIcon` (`views/proxies/list.dart:560`, `dashboard/widgets/proxy_groups.dart:87`). Node rows have no icons in FlClash either.
- Residual (recorded as an F5 limit, not a T4 gap): the custom-profile builder still has no group-icon picker (`CustomProfilePage`/`CustomGroupDef` carry no `icon` field), so a group shows whatever `icon:` its profile YAML carries; the icon sets themselves are device-side only (the core has no icon-set concept — FlClash keeps them in its app DB too).

**Round 3 totals (115 rows; 110 non-N/A): IMPLEMENTED 103 · SIMPLIFIED 7 · MISSING 0 · WRONG 0 · N/A 5.**
Remaining 7 SIMPLIFIED rows: P8, D4, F13, S9, S11, S22, T10.

**Verification (REV, main @ d9545a0):** `bash scripts/build-hap.sh` → BUILD SUCCESSFUL, HAP `entry-default-unsigned.hap` 42,620,472 B (40.6 MiB); `protocol_check` 43/43; `proxy_check` 16/16; `ws5_requests_check` 56/56; `editor_syntax_check` 62/62. Nothing has been run on a device — all runtime behaviour remains compile-only.

---

# Device verification (2026-12-28)

First runtime pass on a real device — **ACO-AL00** (HarmonyOS NEXT, API 26), signed HAP installed over `hdc`
(`hdc install -r`, `aa start -a EntryAbility -b com.flclash.harmony`). Verified on the runtime chain (FINAL-VERIFY on
main @ `7c96d21`, plus the dashboard footer fix that followed):

- install / cold launch; first-run disclaimer gate; bottom tabs and Tools pages smoke.
- connect → the UI dials the VPN extension and auto-attaches to its core: `concord_start` → listen → session file →
  TUN (172.19.0.1, MTU 9000) → `tun.start` → `engine.start`; no markNeedUpdate / onConfigurationUpdate storm, no
  JSERROR.
- stop → session file and socket cleared, extension process exits, UI back to 未运行; a second connect/stop cycle
  reproduces the same result.
- Dashboard footer fix: the core-state footer under the widget list read `store.coreState` / `store.coreDetail` in
  `DashboardView.build()` without a `rev` dependency, so the first-render "starting core" stayed after connect. It
  now goes through `footerVisible()` / `footerText()` gated on the subscribed `@State rev` (same idiom as
  `RequestsView`); on device the footer is gone once connected and comes back with the live detail
  ("VPN extension core closed") after stop.

**Still NOT verified at runtime:** a real subscription profile — `config.apply` compose and real traffic (no profile
is stored on the device). Device note: HarmonyOS allows **one VPN at a time** — disable any other VPN app (e.g.
MeshRoute `xyz.siiloo.meshroute:vpn`) before connecting, otherwise `conn.create()` fails after ~6 ms with
`tunnel start failed: unknown error` (and nothing useful in the system log).
