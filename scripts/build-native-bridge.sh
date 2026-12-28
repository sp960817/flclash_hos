#!/usr/bin/env bash
# Compiles the NAPI bridge (entry/src/main/cpp/napi_init.cpp) into
# entry/libs/arm64-v8a/libconcordbridge.so using the HarmonyOS NDK clang++.
# When entry/libs/arm64-v8a/libconcord.so (the Rust core, see
# build-concord-ohos.sh) exists the bridge links against it and packages tsnet.
# Set FLCLASH_TSNET_PRELOAD=1 to force tsnet into the app namespace at startup.
# Without the core the app still builds and runs in stub mode.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK_NATIVE="${OHOS_NDK:-}"
if [ -z "$SDK_NATIVE" ]; then
  SDK_NATIVE="$(find "$HOME/Library/Huawei/CommandLineTools" "$HOME/Library/OpenHarmony" "/Applications/DevEco-Studio.app" \
    -type d -path "*openharmony/native" 2>/dev/null | head -1 || true)"
fi
if [ -z "$SDK_NATIVE" ] || [ ! -d "$SDK_NATIVE" ]; then
  echo "!! HarmonyOS NDK not found (set OHOS_NDK)" >&2
  exit 1
fi
CXX="$SDK_NATIVE/llvm/bin/aarch64-unknown-linux-ohos-clang++"
SRC="$ROOT/entry/src/main/cpp/napi_init.cpp"
LIBS="$ROOT/entry/libs/arm64-v8a"
mkdir -p "$LIBS"
CORE="$LIBS/libconcord.so"
DEFS=""
LINK=("-L$LIBS")
if [ -f "$CORE" ]; then
  TSNET="$LIBS/libconcord_tsnet.so"
  if [ ! -f "$TSNET" ]; then
    OHOS_NDK="$SDK_NATIVE" bash "$ROOT/scripts/build-tsnet-ohos.sh"
  fi
  elf="$("$SDK_NATIVE/llvm/bin/llvm-readelf" -hd "$TSNET")"
  if ! grep -q 'Machine:.*AArch64' <<< "$elf" ||
     ! grep -q '(SONAME).*\[libconcord_tsnet.so\]' <<< "$elf"; then
    echo "!! expected AArch64 libconcord_tsnet.so; rebuild with scripts/build-tsnet-ohos.sh" >&2
    exit 1
  fi
  # Concord resolves these with dlsym, so the linker alone cannot check them.
  exports="$("$SDK_NATIVE/llvm/bin/llvm-nm" -D --defined-only -j "$TSNET")"
  for symbol in cts_abi_version cts_rx_ring_layout cts_start cts_rx_ring_acquire \
      cts_rx_ring_release cts_rx_space cts_send cts_query_dns cts_control \
      cts_serve_peerapi cts_link_changed cts_stop cts_conn_ready; do
    if ! grep -Fxq "$symbol" <<< "$exports"; then
      echo "!! $TSNET lacks $symbol; rebuild with scripts/build-tsnet-ohos.sh" >&2
      exit 1
    fi
  done
  echo ">> linking bridge against real core: $CORE"
  DEFS="-DFLCLASH_HAVE_CONCORD=1"
  LINK+=(-lconcord)
  # Prefer Concord's lazy dlopen so UI/VPN startup does not require Go.
  case "${FLCLASH_TSNET_PRELOAD:-0}" in
    0) ;;
    1) LINK+=(-Wl,--push-state,--no-as-needed -lconcord_tsnet -Wl,--pop-state) ;;
    *) echo "!! FLCLASH_TSNET_PRELOAD must be 0 or 1" >&2; exit 1 ;;
  esac
else
  echo ">> libconcord.so absent: building stub bridge"
fi
"$CXX" -std=c++17 -O2 -fPIC -shared $DEFS \
  -I"$SDK_NATIVE/sysroot/usr/include" \
  "$SRC" "${LINK[@]}" -lace_napi.z -lhilog_ndk.z \
  -Wl,--no-undefined -Wl,-soname,libconcordbridge.so \
  -o "$LIBS/libconcordbridge.so"
STDLIB="$SDK_NATIVE/llvm/lib/aarch64-linux-ohos/libc++_shared.so"
[ -f "$STDLIB" ] && cp -f "$STDLIB" "$LIBS/libc++_shared.so"
ls -l "$LIBS"
file "$LIBS/libconcordbridge.so" || true
