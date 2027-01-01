#!/usr/bin/env bash
# Build the Concord core (Rust) as libconcord.so for HarmonyOS NEXT (arm64-v8a).
#
# The core is fetched at build time at the exact commit FlClash v0.9.8-pre.1+2 pins
# (see core/concord.pin) into core/concord (gitignored), then built with
# `cargo build --release -p concord-ohos --target aarch64-unknown-linux-ohos`
# using the HarmonyOS NDK's clang as linker/cc, and copied to
# entry/libs/arm64-v8a/libconcord.so for packaging into the HAP.
#
# Usage: bash scripts/build-concord-ohos.sh [--no-copy]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PIN_FILE="$ROOT/core/concord.pin"
CONCORD_COMMIT="$(tr -d ' \n\r' < "$PIN_FILE")"
CONCORD_REPO="${CONCORD_REPO:-https://github.com/concord-net/concord.git}"
CORE_DIR="$ROOT/core/concord"
TARGET="aarch64-unknown-linux-ohos"
OUT_SO="$ROOT/entry/libs/arm64-v8a/libconcord.so"
NO_COPY=0
[ "${1:-}" = "--no-copy" ] && NO_COPY=1

# ---- 1. Rust toolchain (rustup, minimal) -----------------------------------
export PATH="$HOME/.cargo/bin:$PATH"
if ! command -v cargo >/dev/null 2>&1; then
  echo ">> installing rustup (minimal)"
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain none
fi
# Concord pins the toolchain via core/concord/rust-toolchain.toml (1.100.0).
cd "$ROOT"
if [ ! -d "$CORE_DIR/.git" ]; then
  echo ">> fetching concord @ $CONCORD_COMMIT"
  mkdir -p "$CORE_DIR"
  git -C "$CORE_DIR" init -q
  git -C "$CORE_DIR" config core.autocrlf false
  git -C "$CORE_DIR" remote add origin "$CONCORD_REPO" 2>/dev/null || true
  git -C "$CORE_DIR" fetch --depth 1 origin "$CONCORD_COMMIT"
  git -C "$CORE_DIR" checkout -q FETCH_HEAD
fi
# Accept only the pin or exactly the reviewed patches on top of it. Compare
# against an isolated index so repeated builds never reset a developer's edits.
# shellcheck source=scripts/concord-patches.sh
. "$ROOT/scripts/concord-patches.sh"
prepare_concord_patches "$ROOT" "$CORE_DIR" "$CONCORD_COMMIT" || exit 1
TOOLCHAIN="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$CORE_DIR/rust-toolchain.toml")"
TOOLCHAIN="${TOOLCHAIN:-1.100.0}"
echo ">> toolchain $TOOLCHAIN (concord @ $(git -C "$CORE_DIR" rev-parse HEAD))"
if [[ -n "${RUSTUP_TOOLCHAIN:-}" ]]; then
  TOOLCHAIN="$RUSTUP_TOOLCHAIN"
else
  rustup toolchain install "$TOOLCHAIN" --profile minimal
fi
rustup target add "$TARGET" --toolchain "$TOOLCHAIN"

# ---- 2. HarmonyOS NDK toolchain -------------------------------------------
SDK_NATIVE="${OHOS_NDK:-}"
if [ -z "$SDK_NATIVE" ]; then
  SDK_NATIVE="$(find "$HOME/Library/Huawei/CommandLineTools" "$HOME/Library/OpenHarmony" "/Applications/DevEco-Studio.app" \
    -type d -path "*openharmony/native" 2>/dev/null | head -1 || true)"
fi
if [ -z "$SDK_NATIVE" ] || [ ! -d "$SDK_NATIVE" ]; then
  echo "!! HarmonyOS NDK not found (set OHOS_NDK to .../openharmony/native)" >&2
  exit 1
fi
TRIPLE_UNDERSCORE="aarch64_unknown_linux_ohos"
CLANG="$SDK_NATIVE/llvm/bin/aarch64-unknown-linux-ohos-clang"
AR="$SDK_NATIVE/llvm/bin/llvm-ar"
CMAKE_BIN="$SDK_NATIVE/build-tools/cmake/bin"
export PATH="$CMAKE_BIN:$PATH"
if [[ "$OSTYPE" == msys* || "$OSTYPE" == cygwin* ]]; then
  SDK_NATIVE="$(cygpath -m "$SDK_NATIVE")"
  export PATH="$(cygpath -u "$CMAKE_BIN"):$PATH"
  export CMAKE_GENERATOR="${CMAKE_GENERATOR:-Ninja}"
  CLANG="$SDK_NATIVE/llvm/bin/clang.exe"
  AR="$SDK_NATIVE/llvm/bin/llvm-ar.exe"
  export LIBCLANG_PATH="$SDK_NATIVE/llvm/bin"
  export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_RUSTFLAGS="-C link-arg=--target=aarch64-linux-ohos -C link-arg=--sysroot=$SDK_NATIVE/sysroot"
fi
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_LINKER="$CLANG"
export CC_aarch64_unknown_linux_ohos="$CLANG"
export CXX_aarch64_unknown_linux_ohos="$SDK_NATIVE/llvm/bin/aarch64-unknown-linux-ohos-clang++"
if [[ "$OSTYPE" == msys* || "$OSTYPE" == cygwin* ]]; then
  export CXX_aarch64_unknown_linux_ohos="$SDK_NATIVE/llvm/bin/clang++.exe"
fi
export AR_aarch64_unknown_linux_ohos="$AR"
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_AR="$AR"
# CMake-driven C dependencies (BoringSSL/AWS-LC etc.) need the NDK sysroot.
export CMAKE_TOOLCHAIN_FILE_aarch64_unknown_linux_ohos="$SDK_NATIVE/build/cmake/ohos.toolchain.cmake"
export OHOS_ARCH="arm64-v8a"
export BINDGEN_EXTRA_CLANG_ARGS_aarch64_unknown_linux_ohos="--target=aarch64-unknown-linux-ohos --sysroot=$SDK_NATIVE/sysroot -I$SDK_NATIVE/sysroot/usr/include"
export CFLAGS_aarch64_unknown_linux_ohos="--sysroot=$SDK_NATIVE/sysroot"
export CXXFLAGS_aarch64_unknown_linux_ohos="--sysroot=$SDK_NATIVE/sysroot"
export BINDGEN_EXTRA_CLANG_ARGS="--target=aarch64-unknown-linux-ohos --sysroot=$SDK_NATIVE/sysroot -I$SDK_NATIVE/sysroot/usr/include"
export BORING_BSSL_SYSROOT="$SDK_NATIVE/sysroot"
# The OHOS NDK ships libc++ (no libstdc++); some C++ dependents emit -lstdc++.
LINKSTUB="$ROOT/core/linklibs"
mkdir -p "$LINKSTUB"
ln -sf "$SDK_NATIVE/llvm/lib/aarch64-linux-ohos/libc++_shared.so" "$LINKSTUB/libstdc++.so"
ln -sf "$SDK_NATIVE/llvm/lib/aarch64-linux-ohos/libc++_shared.so" "$LINKSTUB/libc++_shared.so"
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_RUSTFLAGS="${CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_RUSTFLAGS:-} -L native=$SDK_NATIVE/llvm/lib/aarch64-linux-ohos -L native=$LINKSTUB"
export AWS_LC_SYS_NO_JITTER_ENTROPY=1

# NOTE: never build aws-lc-sys without the env above (a bare `cargo build` from a shell
# without CC_<target>/CFLAGS_<target> caches an EMPTY libaws_lc_0_47_0_crypto.a and the final
# link then fails with `undefined symbol: aws_lc_0_47_0_*`). If that happened, clean it:
#   cargo clean -p aws-lc-sys --release --target aarch64-unknown-linux-ohos
# ---- 3. Build --------------------------------------------------------------
cd "$CORE_DIR"
LOG="$ROOT/core/concord-build.log"
echo ">> cargo build --release -p concord-ohos --target $TARGET"
cargo build --locked --release -p concord-ohos --target "$TARGET" 2>&1 | tee "$LOG"
SO="$CORE_DIR/target/$TARGET/release/libconcord_ohos.so"
if [ ! -f "$SO" ]; then
  echo "!! expected $SO not found" >&2
  exit 1
fi
LC_ALL=C grep -aFq 'flclash_profile_free' "$SO" || {
  echo "missing Concord profile host" >&2; exit 1
}
echo ">> built: $SO"
ls -l "$SO"
file "$SO" || true
if [ "$NO_COPY" = 0 ]; then
  mkdir -p "$(dirname "$OUT_SO")"
  cp "$SO" "$OUT_SO"
  echo ">> copied to $OUT_SO"
  if command -v sha256sum >/dev/null; then sha256sum "$OUT_SO"; else shasum -a 256 "$OUT_SO"; fi
fi
