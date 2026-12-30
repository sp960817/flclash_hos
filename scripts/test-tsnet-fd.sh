#!/usr/bin/env bash
# Host regression for the OHOS interface getter. Exports the pinned core to a
# temporary tree, applies all reviewed patches, then runs the production
# interfaces()/installPlatform() Go code with the host Go toolchain and the
# `ohos` build tag. (The OHOS Go fork's symbols cannot run on macOS; the test
#'s baseline models its two unclosed AF_INET socket calls.)
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
src="${CONCORD_DIR:-$root/core/concord}"
pin="$(tr -d '[:space:]' < "$root/core/concord.pin")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
git -C "$src" archive "$pin" | tar -xf - -C "$tmp"
for patch in "$root"/core/patches/*.patch; do
  (cd "$tmp" && git apply --unsafe-paths "$patch")
done
cp "$root/tools/tsnet_interface_fd_test.go" "$tmp/crates/tsnet/go/"
cd "$tmp/crates/tsnet/go"
GOTOOLCHAIN=local GOWORK=off GOFLAGS=-mod=mod go test -tags ohos \
  -run '^TestOHOSInterfaceGetterFDs$' -v . 2>&1 | tee "$tmp/out"
grep -q 'fixed (libc getifaddrs getter): .* rounds \[0 0 0 0\]' "$tmp/out"
