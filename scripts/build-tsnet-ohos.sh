#!/usr/bin/env bash
# Usage: CONCORD_DIR=/path/to/concord OHOS_GO_FORK=/path/to/ohos-go \
#   bash scripts/build-tsnet-ohos.sh [output-directory]
# Tested with github.com/star4277/ohos-go at 19667c7abfc332f848b5bd1f293e4aeb0e9991a9
# (Go 1.26.5). Stock Go, including go.mod's suggested toolchain, lacks this GOOS.
set -euo pipefail
fail() { echo "tsnet: $*" >&2; exit 1; }
root="$(cd "$(dirname "$0")/.." && pwd)"
core="${CONCORD_DIR:-$root/core/concord}"
out="${1:-$root/entry/libs/arm64-v8a}"
sdk="${DEVECO_SDK_HOME:-/Applications/DevEco-Studio.app/Contents/sdk}"
bin="${OHOS_NDK:-${OHOS_NATIVE_HOME:-$sdk/default/openharmony/native}}/llvm/bin"
go="${OHOS_GO_FORK:-$HOME/DevEcoStudioProjects/MeshRoute/.deps/ohos-go}/bin/go"
name=libconcord_tsnet.so

pin="$(tr -d '[:space:]' < "$root/core/concord.pin")"
# shellcheck source=scripts/concord-patches.sh
. "$root/scripts/concord-patches.sh"
prepare_concord_patches "$root" "$core" "$pin" || fail "cannot prepare Concord $pin"
[[ -x "$go" ]] || fail "set OHOS_GO_FORK to a built OHOS Go tree"
export GOTOOLCHAIN=local GOWORK=off
"$go" tool dist list | grep -x 'openharmony/arm64' >/dev/null || fail "unsupported Go toolchain"
export CC="$bin/aarch64-unknown-linux-ohos-clang"
[[ -x "$CC" ]] || fail "set OHOS_NDK to the SDK openharmony/native directory"
export GOOS=openharmony GOARCH=arm64 CGO_ENABLED=1
export CGO_CFLAGS='-O2 -ftls-model=global-dynamic'

mkdir -p "$out"
out="$(cd "$out" && pwd)"
tmp="$(mktemp -d /tmp/tsnet-ohos.XXXXXXXX)"
trap 'rm -rf "$tmp"' EXIT
# Keep Go runtime symbols private when loaded alongside other native libraries.
echo '{ global: cts_*; local: *; };' > "$tmp/exports.map"
so="$tmp/$name"
(
  cd "$core/crates/tsnet/go"
  tags="$(tr '\n' ' ' < omit-tags.txt) ohos"
  "$go" build -mod=readonly -buildmode=c-shared -trimpath -buildvcs=false -tags "$tags" \
    -ldflags "-s -w -buildid= -linkmode external -extldflags '-Wl,--version-script=$tmp/exports.map -Wl,-soname,$name -Wl,-z,defs'" \
    -o "$so" .
)

LC_ALL=C grep -aFq 'concord: getifaddrs' "$so" || fail "missing libc interface getter fix"

"$bin/llvm-readelf" -hld "$so" > "$tmp/elf"
grep -q 'Machine:.*AArch64' "$tmp/elf" || fail "wrong architecture"
grep -q ' TLS ' "$tmp/elf" || fail "missing TLS segment"
[[ "$(awk '/\(NEEDED\)/ {print $NF}' "$tmp/elf")" == '[libc.so]' ]] || fail "unexpected dependencies"
"$bin/llvm-readelf" -r "$so" > "$tmp/relocs"
grep -q R_AARCH64_TLSDESC "$tmp/relocs" || fail "missing dynamic TLS descriptor"
if grep -q R_AARCH64_TLS_TPREL "$tmp/relocs"; then fail "initial-exec TLS cannot be loaded safely"; fi

# Check all Rust loader entry points, including optional memory reporting.
sed -n 's/.*get_ptr("\(cts_[a-z_]*\)").*/\1/p' "$core/crates/tsnet/src/lib.rs" | sort -u > "$tmp/expected"
"$bin/llvm-nm" -D --defined-only "$so" | awk '{print $NF}' | sort > "$tmp/actual"
diff -u "$tmp/expected" "$tmp/actual" || fail "unexpected tsnet ABI"
mv "$so" "$out/$name"
echo "$out/$name"
