#!/usr/bin/env bash
# macOS host, real loopback sockets. Run after fetching the pinned core.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$HOME/.cargo/bin:$PATH"
sdk="${DEVECO_SDK_HOME:-/Applications/DevEco-Studio.app/Contents/sdk}"
export PATH="$PATH:$sdk/default/openharmony/native/build-tools/cmake/bin"
command -v cmake >/dev/null
command -v lsof >/dev/null
src="${CONCORD_DIR:-$root/core/concord}"
pin="$(tr -d '[:space:]' < "$root/core/concord.pin")"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
git -C "$src" archive "$pin" | tar -xf -
dir=crates/proxy/src/dgram
cp "$root/tools/concord_fd_test.rs" "$dir/"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$src/target-host}"
run_sample() {
  sed -i.bak '/^pub(super) mod tests {/a\
    include!("concord_fd_test.rs");
' "$dir/stream.rs"
  FD_SAMPLE_MODE="$1" cargo test --locked -p concord-proxy --lib dgram::stream::tests::closed_stream_socket_count -- --exact --nocapture 2>&1 | tee "$tmp/result"
  grep -q "test result: ok. 1 passed" "$tmp/result"
}
case "${1:-}" in
  --compare)
    run_sample baseline
    mv "$dir/stream.rs.bak" "$dir/stream.rs"
    ;;
  '') ;;
  *) echo 'usage: test-concord-fd.sh [--compare]' >&2; exit 2 ;;
esac
git apply "$root/core/patches/stream-drain.patch"
run_sample fixed
cargo test --locked -p concord-proxy --lib dgram::stream::tests -- --skip closed_stream_socket_count
