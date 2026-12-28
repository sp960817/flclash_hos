#!/usr/bin/env bash
# Builds the NAPI bridge (stub or real-core depending on libconcord.so) and the
# HarmonyOS HAP via hvigorw. Prints the HAP path.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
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
echo ">> HAP: $HAP"
ls -l "$HAP"
