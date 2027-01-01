> Historical record for v0.9.7. For v0.9.8-pre.1+2 and Concord `c6d556a`, see [migration notes](MIGRATION-0.9.8.md). Old pins, patches and device results below belong to the original audit.

# Concord core build status (libconcord.so for HarmonyOS NEXT)

**STATUS: BUILT ✅** — the real Concord core is compiled, linked and packaged in the HAP.

The hashes and sizes below describe the original unpatched build. Current builds
apply [the socket lifetime fix](VPN-SOCKET-FD.md) on top of the same pin and
verify the packaged ELF. See that note for the current build and test commands.

## Original result

| Item | Value |
| --- | --- |
| Source | `concord-net/concord` @ `75f4014f32e149732979cf167485820199263400` (FlClash v0.9.7 pin, `core/concord.pin`) |
| Crate / target | `concord-ohos` (cdylib, soname `libconcord.so`) / `aarch64-unknown-linux-ohos` |
| Toolchain | Rust 1.100.0 (concord `rust-toolchain.toml`), OHOS NDK `aarch64-unknown-linux-ohos-clang` (15.0.4) |
| Artifact | `entry/libs/arm64-v8a/libconcord.so` — 32,465,808 bytes, `ELF 64-bit LSB shared object, ARM aarch64, stripped` |
| sha256 | `35ecf0a8017972b20a8c8473d8fc373ecba0d2d20ce20fcf07bb263b6327d0d3` |
| SONAME / NEEDED | `libconcord.so` / `libhilog_ndk.z.so`, `libc++_shared.so`, `libc.so` |
| Exported ABI (`llvm-nm -D --defined-only`) | 10 `T concord_*`: `concord_start`, `concord_set_platform_host`, `concord_listen`, `concord_listen_stop`, `concord_adopt_fd`, `concord_open`, `concord_open_callback`, `concord_send`, `concord_close`, `concord_init_dart_api` |
| Bridge | `entry/libs/arm64-v8a/libconcordbridge.so` — 27,904 bytes, `NEEDED libconcord.so` (linked with `FLCLASH_HAVE_CONCORD=1`), sha256 `e77e789eb4e6bbe19425e1734b72f3c243ba938679087de96cf95d4b34a856ea` (bridge version string now `concord-ohos bridge @ 75f4014`) |
| HAP | `entry/build/default/outputs/default/entry-default-unsigned.hap` — 34,482,497 bytes, sha256 `e4f6c953622f6302f9f007f7b370db175f4e24317b2b921f90aa5231d604a83c`; contains `libs/arm64-v8a/libconcord.so` (32,465,576 B stripped copy), `libconcordbridge.so` (15,520 B), `libc++_shared.so`, `ets/modules.abc` |

## One command

```bash
bash scripts/build-concord-ohos.sh   # clone @ pin if needed, rustup toolchain/target, cargo build, copy .so
bash scripts/build-hap.sh            # bridge (auto real-core mode) + ohpm install + hvigorw assembleHap
```

## Root cause of the earlier link failure (now fixed)

The failed link (`undefined symbol: aws_lc_0_47_0_EVP_PKEY_CTX_new`, ~100 more) was **not** an
OHOS/aws-lc incompatibility — it was a poisoned build cache:

- A one-off manual `cargo build` run **without** the `CC_aarch64_unknown_linux_ohos` /
  `CFLAGS_aarch64_unknown_linux_ohos` env made `aws-lc-sys`'s CMake configure with
  `CMAKE_C_COMPILER=/usr/bin/cc` (host macOS clang) and produce an **empty** archive
  (96 bytes, `ar t` → only `__.SYMDEF SORTED`; `nm --defined-only` → 0 symbols). Cargo then kept
  that unit fresh (`build/aws-lc-sys/<hash>/out/build/artifacts/libaws_lc_0_47_0_crypto.a`) and the
  final link used it.
- Fix: `cargo clean -p aws-lc-sys --release --target aarch64-unknown-linux-ohos`, then run
  `scripts/build-concord-ohos.sh` (which exports the NDK clang as `CC_<target>`/`CXX_<target>`/linker).
  The rebuilt cache shows `CMAKE_ASM_COMPILER=…/native/llvm/bin/clang` and a 5.7 MB
  `libaws_lc_0_47_0_crypto.a`, and the link succeeds.
- The script now carries a warning comment about this pitfall. **Always build through
  `scripts/build-concord-ohos.sh`, never a bare `cargo build`.**

### Env the script exports (all needed)

```bash
SDK_NATIVE=~/Library/Huawei/CommandLineTools/26.0.1/command-line-tools/sdk/default/openharmony/native
export PATH="$SDK_NATIVE/build-tools/cmake/bin:$PATH"            # cmake + ninja for BoringSSL/AWS-LC
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_LINKER="$SDK_NATIVE/llvm/bin/aarch64-unknown-linux-ohos-clang"
export CC_aarch64_unknown_linux_ohos="$SDK_NATIVE/llvm/bin/aarch64-unknown-linux-ohos-clang"
export CXX_aarch64_unknown_linux_ohos="$SDK_NATIVE/llvm/bin/aarch64-unknown-linux-ohos-clang++"
export AR_aarch64_unknown_linux_ohos="$SDK_NATIVE/llvm/bin/llvm-ar"
export CMAKE_TOOLCHAIN_FILE_aarch64_unknown_linux_ohos="$SDK_NATIVE/build/cmake/ohos.toolchain.cmake"
export BINDGEN_EXTRA_CLANG_ARGS_aarch64_unknown_linux_ohos="--target=aarch64-unknown-linux-ohos --sysroot=$SDK_NATIVE/sysroot -I$SDK_NATIVE/sysroot/usr/include"
export BINDGEN_EXTRA_CLANG_ARGS="--target=aarch64-unknown-linux-ohos --sysroot=$SDK_NATIVE/sysroot -I$SDK_NATIVE/sysroot/usr/include"
export BORING_BSSL_SYSROOT="$SDK_NATIVE/sysroot"
export CFLAGS_aarch64_unknown_linux_ohos="--sysroot=$SDK_NATIVE/sysroot"
export CXXFLAGS_aarch64_unknown_linux_ohos="--sysroot=$SDK_NATIVE/sysroot"
export AWS_LC_SYS_NO_JITTER_ENTROPY=1
# OHOS NDK ships libc++ only; some C++ dependents emit -lstdc++:
ln -sf "$SDK_NATIVE/llvm/lib/aarch64-linux-ohos/libc++_shared.so" core/linklibs/libstdc++.so
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_RUSTFLAGS="-L native=$SDK_NATIVE/llvm/lib/aarch64-linux-ohos -L native=$PWD/core/linklibs"
cargo build --release -p concord-ohos --target aarch64-unknown-linux-ohos   # ~3 min after warm deps
```

Notes:
- `cmake`/`ninja` are not on PATH by default; the NDK ships them under `native/build-tools/cmake/bin`.
- Concord's `.agents/embedding.md` notes upstream also builds OHOS with
  `BORING_BSSL_RUST_CPPLIB=c++_static` ("links BoringSSL against the SDK's static C++ runtime").
  We did not need it: the `-lstdc++` → `libc++_shared.so` shim resolved the link, and the
  packaged HAP carries `libc++_shared.so` next to the core and the bridge.
- Full cargo output of the successful build: `docs/core-build.log`.

## Verification steps performed

```bash
file entry/libs/arm64-v8a/libconcord.so
#   ELF 64-bit LSB shared object, ARM aarch64, version 1 (SYSV), dynamically linked, stripped
llvm-nm -D --defined-only entry/libs/arm64-v8a/libconcord.so | grep ' T concord_'
#   concord_adopt_fd, concord_close, concord_init_dart_api, concord_listen, concord_listen_stop,
#   concord_open, concord_open_callback, concord_send, concord_set_platform_host, concord_start
llvm-readelf -d entry/libs/arm64-v8a/libconcord.so | grep -E 'NEEDED|SONAME'
#   NEEDED libhilog_ndk.z.so, libc++_shared.so, libc.so; SONAME libconcord.so
llvm-readelf -d entry/libs/arm64-v8a/libconcordbridge.so | grep NEEDED
#   NEEDED libconcord.so, libace_napi.z.so, libhilog_ndk.z.so, libc++_shared.so, libc.so
unzip -l entry/build/default/outputs/default/entry-default-unsigned.hap | grep libs
#   libs/arm64-v8a/libconcord.so (32,465,576 B), libconcordbridge.so (15,520 B), libc++_shared.so
bash scripts/build-hap.sh   # -> hvigor BUILD SUCCESSFUL
```

## Remaining unknowns (device-side; no HarmonyOS device/emulator attached)

- The core has never been executed: `dlopen` of libconcord.so on OHOS, `concord_start()`,
  `concord_listen()` on a LocalSocket path, the `concord-ipc/1` handshake from ArkTS, `core.hello`
  and the RPC method parameter shapes (written from FlClash's `rpc_core_api.dart` and Concord's
  `schema/api.json`) are compile-verified only.
- TUN creation, `concord_adopt_fd` hand-off, protect callback plumbing and VPN permission
  behaviour are untested on device.
- The HAP is unsigned (no signing profile in `build-profile.json5`); installation needs a signing
  config from the user's DevEco Studio.
- Note from concord `.agents/embedding.md`: the extension's core should be the one applying configs
  (only one core may apply); today UI and extension each start their own in-process core.
