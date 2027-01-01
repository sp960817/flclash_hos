# FlClash v0.9.8-pre.1+2 · HarmonyOS NEXT

The baseline is [FlClash v0.9.7](https://github.com/concord-net/FlClash/tree/v0.9.7).
The [target release](https://github.com/concord-net/FlClash/releases/tag/v0.9.8-pre.1%2B2)
was published on 2026-12-31 at 16:02 UTC. Its [source tree](https://github.com/concord-net/FlClash/tree/7fe521aa8125e8c4d75bacdaeb2084bf137f00a3)
pins [Concord c6d556a](https://github.com/concord-net/concord/tree/c6d556a108df6e2127832515b945c9c2cc086fa1).
The tag still lists 0.9.7 first in CHANGELOG.md and changelog.json. Use the release notes,
the tag diff and the submodule tree entry for this prerelease. The local version code
9080002 advances 9070000 and keeps the bundle identifier com.flclash.harmony.

## Scope

| Area | Native implementation |
| --- | --- |
| Core | 72 schema methods, previously 80. Added rule.match and network.closeIdle. Engine startup sends an empty parameter object. Session authentication and TUN descriptor ownership stay unchanged. |
| Profiles | Local N-API worker for inspection, preview, decryption, subscription decoding and final composition. Applies source.whole with SHA-256. The editor preserves unknown DNS keys. Profile extension controls global rules. |
| Proxies | Unavailable reasons on both group layouts. Test batches skip unusable nodes. Provider updates distinguish rule and proxy providers. Resource errors expand on tap. |
| DNS and Lookup | Custom profile server lists, exit picker, geosite:cn policy, default servers, rename propagation. Lookup runs rule matching and A/AAAA queries independently. DNS records show timeouts. |
| Network | Foreground rules for Wi-Fi, cellular and Ethernet. Explicit run, pause or manual mode. The VPN extension asks the engine to close idle connections on screen off. Network updates carry the default interface and IPv4 gateway on link changes. |
| Tailscale | Native Rust implementation, stored-key login, exit changes via recipe application. Removed the obsolete exit-node LAN switch and Go sidecar. |
| Dashboard and usage | Switches on traffic, Tailscale and MITM cards, including HTTP capture. Decryption retains a confirmation step. Sortable usage table at 620 vp and above. |
| MITM | Link preview in the new module editor. Unrecognized platform requirements are evaluated by the pinned parser. HTTP capture has a switch and six entry limits. Capture query sends only supported filters. Status counts use the loaded pages. |
| Backup | WebDAV uses a distinct timestamped archive for each upload. Restore lists remote ZIPs and retains profile-only or full restore scope. |

The existing custom-profile builder already has proxy and proxy-provider forms.
The upstream release does not introduce SMS access. This port adds no SMS permission.
The official ohos/ tree uses Flutter and a separate host. This client retains ArkUI and
the existing VPN extension session.

## Build and checks

Use a clean core/concord checkout at the pin, or let the build script fetch it.
Preserve any work in an older checkout before moving it aside. The script checks the
exact patch set and rejects unexpected edits. The old stream-drain and Go patches
do not apply to the new tree. Remove any obsolete libconcord_tsnet.so from the
local build outputs before packaging.

```bash
bash scripts/build-concord-ohos.sh
bash scripts/build-hap.sh
for test in tools/*_check.mjs; do node "$test" || exit 1; done
```

On Windows use Git Bash, DevEco Studio with API 26, Rust 1.100.0, and a working
host C/C++ toolchain matching the Rust host. Set OHOS_NDK to the OpenHarmony native
directory using a path without spaces (a directory junction also works). Set
DEVECO_STUDIO_HOME, DEVECO_SDK_HOME and JAVA_HOME to the installation, sdk and jbr
directories. Put DevEco's Node directory on PATH for hvigor and use Node 24+
for the checks. The build targets aarch64-unknown-linux-ohos. The script verifies
the core and bridge against the HAP, allowing the SDK strip step.

Validation on Windows used the project build scripts and API 26 Release SDK.
The unsigned HAP contains the ARM64 Rust core, its N-API bridge and libc++.
The archive passed CRC and native binary comparison checks. The RPC name check
covers literal method names and does not validate every parameter or response.

## Remaining differences

- No device run for this revision. Test VPN start/stop, reconnection after sleep,
  imports, profile switching, real DNS exits and Tailscale with a signed HAP.
- On-demand runs while the UI is foregrounded and a physical default network is
  visible. It has no background wake trigger or SSID policy.
- The DNS form edits the China policy and standard server lists. Arbitrary policy
  groups still use the configuration editor. The MITM link preview imports a local
  copy. The local composer has no persistent script-result cache.
- The upstream host's MCP server, full subscription-to-local-exit pairing workflow,
  dashboard flag transition and some platform-specific UI
  refinements are outside the implemented subset. New UI strings use Chinese and
  English fallback. Earlier parity counts and device reports apply only to v0.9.7.
