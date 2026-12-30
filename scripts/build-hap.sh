#!/usr/bin/env bash
# Builds the NAPI bridge (stub or real-core depending on libconcord.so) and the
# HarmonyOS HAP via hvigorw. Prints the HAP path.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
# Reject a stale real core before assembling or signing the archive.
core=entry/libs/arm64-v8a/libconcord.so
if [[ -f "$core" ]] && ! LC_ALL=C grep -aFq 'closed datagram stream drain expired' "$core"; then
  echo "Rebuild the patched core with bash scripts/build-concord-ohos.sh" >&2
  exit 1
fi
bash scripts/build-native-bridge.sh
export DEVECO_DIR="${DEVECO_STUDIO_HOME:-/Applications/DevEco-Studio.app/Contents}"
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-$DEVECO_DIR/sdk}"
export JAVA_HOME="${JAVA_HOME:-$DEVECO_DIR/jbr/Contents/Home}"
export PATH="$DEVECO_DIR/tools/node/bin:$DEVECO_DIR/tools/ohpm/bin:$PATH"
ohpm install
"$DEVECO_DIR/tools/hvigor/bin/hvigorw" assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
HAP="$ROOT/entry/build/default/outputs/default/entry-default-signed.hap"
if [ ! -f "$HAP" ]; then
  HAP="$ROOT/entry/build/default/outputs/default/entry-default-unsigned.hap"
fi
# Verify the selected archive, including incremental and signed builds. Hvigor
# normally strips native libraries, so accept either original or stripped ELF.
ABI=arm64-v8a
if [ -f "entry/libs/$ABI/libconcord.so" ]; then
  BIN="$DEVECO_SDK_HOME/default/openharmony/native/llvm/bin"
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  for name in libconcord.so libconcordbridge.so libconcord_tsnet.so; do
    unzip -p "$HAP" "libs/$ABI/$name" > "$TMP/$name"
    if ! cmp -s "entry/libs/$ABI/$name" "$TMP/$name"; then
      "$BIN/llvm-strip" --strip-all -o "$TMP/stripped" "entry/libs/$ABI/$name"
      if ! cmp -s "$TMP/stripped" "$TMP/$name"; then
        echo "!! $name in $HAP differs from this build" >&2
        exit 1
      fi
    fi
  done
  LC_ALL=C grep -aFq 'closed datagram stream drain expired' "$TMP/libconcord.so"
  if [ -f "entry/libs/$ABI/libconcord_tsnet.so" ]; then
    LC_ALL=C grep -aFq 'concord: getifaddrs' "$TMP/libconcord_tsnet.so" ||
      { echo "!! packaged tsnet lacks the OHOS interface getter fix" >&2; exit 1; }
  fi
  dynamic="$("$BIN/llvm-readelf" -d "$TMP/libconcordbridge.so")"
  preload=0
  if grep -q '(NEEDED).*\[libconcord_tsnet.so\]' <<< "$dynamic"; then
    preload=1
  fi
  if [ "$preload" != "${FLCLASH_TSNET_PRELOAD:-0}" ]; then
    echo "!! packaged bridge has unexpected tsnet dependency (preload=$preload)" >&2
    exit 1
  fi
fi
echo ">> HAP: $HAP"
ls -l "$HAP"
