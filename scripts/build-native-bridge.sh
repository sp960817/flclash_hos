#!/usr/bin/env bash
# Compiles the NAPI bridge (entry/src/main/cpp/napi_init.cpp) into
# entry/libs/arm64-v8a/libconcordbridge.so using the HarmonyOS NDK clang++.
# When entry/libs/arm64-v8a/libconcord.so (the Rust core, see
# build-concord-ohos.sh) exists the bridge links against it.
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
  DEFS="-DFLCLASH_HAVE_CONCORD=1"
  LINK+=(-lconcord)
else
  echo ">> libconcord.so absent: building stub bridge"
fi
if [[ "$OSTYPE" == msys* || "$OSTYPE" == cygwin* ]]; then
  CXX="$SDK_NATIVE/llvm/bin/clang++.exe"
  LINK+=(--target=aarch64-linux-ohos "--sysroot=$SDK_NATIVE/sysroot" -D__MUSL__)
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
