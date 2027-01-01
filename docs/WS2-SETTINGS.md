> Historical record for v0.9.7. For v0.9.8-pre.1+2 and Concord `c6d556a`, see [migration notes](MIGRATION-0.9.8.md). Old pins, patches and device results below belong to the original audit.

# WS2 — Settings & config pages

WS2 replaces the legacy `components/SettingsView.ets` with the FlClash v0.9.7 settings
pages (General / TUN / DNS / Sniffer / NTP / Hosts / User agents / Port / On-demand)
on a generic form engine. Everything is compile-verified (`bash scripts/build-hap.sh` →
BUILD SUCCESSFUL); no device run yet (same boundary as the rest of the port).

## Files

| File | Role |
| --- | --- |
| `entry/src/main/ets/components/form/FormTypes.ets` | form engine data types (`FormField`, `FormOption`, `FIELD_*`) + pure helpers |
| `entry/src/main/ets/components/form/FormFields.ets` | form renderer: text, number, switch, segmented, select sheet, list<string> sheet, map<string,string> sheet, nested sheet (children: list + segmented) |
| `entry/src/main/ets/components/form/FormFieldsInline.ets` | inline rows only (switch/text/number/segmented), for use inside a page's own Scroll |
| `entry/src/main/ets/services/models/ConfigModels.ets` | FlClash override key specs + defaults (DNS 31, Sniffer 11, NTP 6, TUN 14, General 4), `overrideKeyPatchPath`, `tunPatchOf`, `corsPatchOf` |
| `entry/src/main/ets/services/ConfigApi.ets` | `ConfigApi.general()` → `config.general`; `ConfigApi.patch()` → `config.patch`; `ConfigApi.validate()` → `config.validate` |
| `entry/src/main/ets/services/state/SettingsState.ets` | `FeatureState` key `'settings'`: mirror of `config.general`, `patch()`, local prefs (`SettingsStore` `settings.*`), local TUN creation params (`AppStore.settings`) |
| `entry/src/main/ets/services/state/OverrideState.ets` | `FeatureState` key `'overrides'`: per-profile override entries in `filesDir/overrides.json`; **`getOverridePatch(profileId)`** contract below |
| `entry/src/main/ets/components/settings/OverridePage.ets` | generic override editor for a section (dns / sniffer / ntp / tun / general): picked entries as form rows, "Override entries" sheet to add/remove keys |
| `entry/src/main/ets/components/settings/GeneralPage.ets` | General page (S2) |
| `entry/src/main/ets/components/settings/TunPage.ets` | TUN page (S3): config.patch tun + read-only applied TUN + local TUN params + link to TUN overrides |
| `entry/src/main/ets/components/settings/PortPage.ets` | mixedPort editor (config.patch) + read-only listener ports |
| `entry/src/main/ets/components/settings/HostsPage.ets` | Hosts map editor (S7) |
| `entry/src/main/ets/components/settings/UserAgentsPage.ets` | User agents (S8) |
| `entry/src/main/ets/components/settings/OnDemandPage.ets` | On-demand (S9, local-only) |
| `entry/src/main/ets/components/settings/Ws2Nav.ets` | `Ws2Nav` + `Ws2Bodies` + `Ws2PageHost` / `Ws2NestedFrame` — nested navigation inside WS2 pages |
| `entry/src/main/ets/components/settings/register.ets` | `registerWs2Pages()` — registers all WS2 routes (idempotent) |
| `entry/src/main/ets/components/SettingsView.ets` | rewritten settings hub (core status card + theme/language + WS2 page list) |

## Routing — `registerWs2Pages()`

Called by the integration thread from `pages/SubPages.ets` (append-only). `SettingsView.aboutToAppear`
also calls it (idempotent) so the routes exist even before that line is added.

| Route id | Title key | Page |
| --- | --- | --- |
| `general` | `K.general` | `GeneralPage` |
| `tun` | `K.tun` | `TunPage` |
| `tun_override` | `K.overrideEntries` | `OverridePage(section='tun')` |
| `dns` | `'dns'` | `OverridePage(section='dns')` |
| `sniffer` | `K.sniffer` | `OverridePage(section='sniffer')` |
| `ntp` | `'ntp'` | `OverridePage(section='ntp')` |
| `hosts` | `'hosts'` | `HostsPage` |
| `user_agents` | `K.userAgent` | `UserAgentsPage` |
| `port` | `K.port` | `PortPage` |
| `ondemand` | `K.onDemand` | `OnDemandPage` |
| `general_override` | `K.overrideEntries` | `OverridePage(section='general')` |

Every route is registered with the shared `ws2HostBuilder` → `Ws2PageHost({rootRoute, param})`.
`Ws2PageHost` renders the page body from `Ws2Bodies` (direct builders, not the registry, so there is
no recursion) and keeps a local nested stack: `Ws2Nav.open(route, param)` (used by GeneralPage/TunPage
links) pushes a `Ws2NestedFrame` (back header + page). `SettingsView` binds the same `Ws2Nav` handler,
so the settings hub and its sub-pages share one stack. Route bodies resolve from `Ws2Bodies` first and
then `SubPageRegistry`, so `Ws2Nav.open('theme')` / `open('language')` reach the WS1 ThemePage /
LanguagePage when those routes exist.

The `param` of a WS2 route is the profile id for the override pages (so `dns`, `hosts`, … can be pushed
with a profile id from WS3: `Ws2Nav.open('dns', String(profileId))`); `''` means `'default'`.

## config.patch mapping (concord pin 75f4014, `ConfigPatchParams` — 21 fields)

`TunPatch` accepts only `enable` (required), `device`, `autoRoute`.

| General page row | RPC / storage |
| --- | --- |
| port (row) → PortPage `mixedPort` | `config.patch {mixedPort}` (u16) |
| allowLan | `config.patch {allowLan}` |
| externalController | `config.patch {externalController: '127.0.0.1:9090' \| ''}` (host-only, shadow pref) |
| externalControllerSecret | `config.patch {secret}` (host-only, shadow pref) |
| externalControllerCors | `config.patch {externalControllerCors: {allowOrigins:['*'], allowPrivateNetwork:true} \| {allowOrigins:[]}}` (mapping of FlClash's bool) |
| authentication + account + password | `config.patch {authentication: ['user:pass']}` / `[]` (GeneralState reports user names only; password shadow pref) |
| alwaysFindProcess | `config.patch {findProcessMode: 'always' \| 'strict'}` (forced on + disabled while trafficUsage is on, as FlClash) |
| general override keys | Recipe patch (`/unified-delay`, `/tcp-concurrent`, `/ipv6`, `/test-url`) **and** `config.patch {unifiedDelay\|tcpConcurrent\|ipv6}` mirror |
| delayTestTimeout | local pref `settings.delayTestTimeout` (default 8000; options 500/1000/2000/5000/8000) |
| trafficUsage (trafficStatistics) | local pref `settings.trafficStatistics` |
| autoCloseConnections | local pref `settings.closeConnections` |
| onlyStatisticsProxy | local pref `settings.onlyStatisticsProxy` |
| checkCertificate | local pref `settings.checkCertificate` |
| logcat | local pref `settings.openLogs` |
| autoRun | local pref `settings.autoRun` |
| appendSystemDns | local pref `settings.appendSystemDns` (WS3 Recipe: append `system://` to `/dns/nameserver`) |
| userAgent (row) | route `user_agents` → Recipe `/global-ua` |
| Hosts (row) | route `hosts` → Recipe `/hosts` merge |
| onDemand (row) | route `ondemand` (local only) |

`config.compile` is not used. `ConfigApi.validate(path)` (`config.validate {profile:{path}}`) is
implemented and exported for WS3.

## TUN page (S3)

* **Core TUN** — `config.patch {tun: {enable}}`, `{tun:{enable, autoRoute}}`, `{tun:{enable, device}}`
  (`tunPatchOf(enable, device, autoRoute)`, `autoRoute < 0` omits the field).
* **Applied TUN (read-only)** — `config.general` → `tun.autoDetectInterface`, `tun.mtu`,
  `tun.dnsHijack`, `tun.device` (from the profile / Recipe patch; not patchable).
* **Local TUN** — VpnExtension `conn.create` + `tun.start` params kept in `AppStore.settings`:
  `mtu` (1280–65535, default 9000), `ipv4Address` (172.19.0.1, /30), `dnsServer` (223.5.5.5, + 172.19.0.2
  in VpnExtension), `ipv6Enabled` (adds fdfe:dcba:9876::1/126 + dns ::2). **local, NOT config.patch.**
* **TUN overrides** — `tun_override` route → `OverridePage(section='tun')` (FlClash `TunOverrideKey`, 14 keys).

## Override model (S4–S8) and the Recipe patch contract

FlClash v0.9.7 lets a profile "override" DNS / Sniffer / NTP / TUN / Hosts / global-ua: the user picks
keys, edits values, and `lib/common/recipe.dart recipePatchOf` writes them over the profile as Recipe
`patch` entries (`PatchEntry.toJson` → `{op, path, value?}` with JSON-pointer paths).

`services/state/OverrideState.ets` stores per profile (`filesDir/overrides.json`):

```json
{ "profiles": { "<profileId>": { "dns.enable": true, "dns.fallback-filter.geoip": true,
    "sniffer.sniff.HTTP": {"ports": ["80"], "override-destination": true}, "hosts": {"a.com": "1.2.3.4"} } },
  "globalUa": "clash-verge/v2.4.2", "userAgents": ["clash-verge/v2.4.2", "ClashforWindows/0.19.23"] }
```

Keys are flat: `<section>.<flclash override path>`; sections `dns` (31 keys), `sniffer` (11),
`ntp` (6), `tun` (14), `general` (4). `hosts` is the special map key.

### Contract for WS3 (Recipe apply)

```ts
import { getOverridePatch, OverrideRecipePatch } from '../services/state/OverrideState';
// or: OverrideState.get().getOverridePatch(profileId)

const p: OverrideRecipePatch | null = getOverridePatch(profileId);
if (p !== null) {
  // p.entries: Record<string, Object>[] = FlClash Recipe patch entries (append to the recipe patch)
  // p.toJson(): Record<string, Object> = { patch: [...] }
  recipe['patch'] = [...ownPatchEntries, ...p.entries];   // conceptually
}
```

Returned `entries` (only `replace` and `merge`, no `if` conditions):

| Stored key | Entry |
| --- | --- |
| `dns.enable` | `{op:'replace', path:'/dns/enable', value:true}` |
| `dns.fallback-filter.geoip` | `{op:'replace', path:'/dns/fallback-filter/geoip', value:true}` |
| `dns.nameserver` (empty list) | skipped (FlClash `_sentDnsKeys`: the core refuses DNS on with no nameserver) |
| `sniffer.sniff.HTTP` | `{op:'replace', path:'/sniffer/sniff/HTTP', value:{ports:[…], 'override-destination'?:bool}}` (omitted when neither ports nor override is set) |
| `ntp.server` | `{op:'replace', path:'/ntp/server', value:'…'}` |
| `tun.mtu` | `{op:'replace', path:'/tun/mtu', value:9000}`; `tun.include-uid`/`exclude-uid`/`exclude-src-port`/`exclude-dst-port` are emitted as number lists |
| `general.test-url` | `{op:'replace', path:'/test-url', value:'…'}` (top-level, no `/general` segment) |
| `hosts` | `{op:'merge', path:'/hosts', value:{domain:['1.2.3.4', …]}}` (value split on spaces/commas) |
| `globalUa` (User agents page) | `{op:'replace', path:'/global-ua', value:'…'}` (only when picked; `''` = default, no entry) |

Order of entries: general → tun → sniffer → global-ua → hosts → dns → ntp.
`getOverridePatch` returns `null` when the profile has no overrides.
`getOverridePatchJson(profileId)` returns `{patch:[…]}` or null.

WS3 owns the rest of the Recipe (source/script/providers/general/rules/mesh/inbounds, the appendSystemDns
`system://` append) and must not emit conflicting entries for the paths above when the WS2 overrides are
merged (recommended: WS2 entries last, or WS3 skip its own DNS/TUN/sniffer/NTP/hosts/global-ua entries).

`OverrideState` also exposes `keysOf(profileId)`, `has(profileId, key)`, `get/set/remove(profileId, key)`,
`clearProfile(profileId)`, `copyProfile(fromId, toId)`, `hosts(profileId)`, `setHosts(...)`,
`userAgents()/setUserAgents()`, `globalUa()/setGlobalUa()/effectiveGlobalUa()`.

Note: `OverrideState` is registered with `AppStore.registerFeature` under key `'overrides'` and calls
`host.requestRender()` on every change, so `AppStore.subscribe` listeners re-render.

## Local-only vs core (honest summary)

* **Core (config.patch / config.general)**: mixedPort, allowLan, externalController, secret,
  externalControllerCors, authentication, findProcessMode, tun.enable/device/autoRoute,
  unifiedDelay/tcpConcurrent/ipv6 (mirror), plus `config.general` read (ports, tun state, mode, logLevel,
  globalUa, …).
* **Local prefs (SettingsStore `settings.*`)**: delayTestTimeout, trafficStatistics, closeConnections,
  onlyStatisticsProxy, checkCertificate, openLogs, autoRun, appendSystemDns, extController, secret, cors,
  authPass, onDemand.
* **Local TUN (AppStore.settings → VpnExtension)**: mtu, ipv4Address, dnsServer, ipv6Enabled.
* **Recipe patch only (no config.patch field in the pin)**: dns.* (31), sniffer.* (11), ntp.* (6),
  tun.* overrides (14), hosts, global-ua, test-url.
* **Not ported**: autoLaunch / silentLaunch / minimizeOnExit (desktop/Android only),
  externalController secret generation on enable (we generate a random account+password when
  authentication is enabled with empty fields, as FlClash does, but not a secret),
  per-key validation of DNS list entries (free-form list editor).
