# Concord core build status (libconcord.so for HarmonyOS NEXT)

**Target:** `concord-ohos` (`bins/ohos`, cdylib, soname `libconcord.so`) from
`concord-net/concord` @ `75f4014f32e149732979cf167485820199263400` (the commit FlClash v0.9.7 pins,
stored in `core/concord.pin`), triple `aarch64-unknown-linux-ohos`, Rust 1.100.0 (concord's
`rust-toolchain.toml`).

**Result: NOT built in this timebox.** Every Cargo crate compiles; the final link of
`libconcord.so` fails on missing `aws_lc_0_47_0_*` symbols (see below). The script is kept as-is
and the app builds/packages with the stub NAPI bridge (no `libconcord.so` in the HAP).

## What was run

```bash
# 1. clone pinned commit (skipped by the script when core/concord exists)
git init core/concord && git -C core/concord remote add origin https://github.com/concord-net/concord.git
git -C core/concord fetch --depth 1 origin 75f4014f32e149732979cf167485820199263400
git -C core/concord checkout FETCH_HEAD

# 2. toolchain
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain none
rustup toolchain install 1.100.0 --profile minimal
rustup target add aarch64-unknown-linux-ohos --toolchain 1.100.0

# 3. core build (scripts/build-concord-ohos.sh)
cd core/concord
SDK_NATIVE=~/Library/Huawei/CommandLineTools/26.0.1/command-line-tools/sdk/default/openharmony/native
export PATH="$SDK_NATIVE/build-tools/cmake/bin:$PATH"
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
# OHOS NDK has libc++ only; symlink shim for -lstdc++
ln -sf "$SDK_NATIVE/llvm/lib/aarch64-linux-ohos/libc++_shared.so" core/linklibs/libstdc++.so
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_RUSTFLAGS="-L native=$SDK_NATIVE/llvm/lib/aarch64-linux-ohos -L native=$PWD/core/linklibs"
cargo build --release -p concord-ohos --target aarch64-unknown-linux-ohos
```

Full output of the last run: `docs/core-build.log`.

## Errors hit and what fixed them

| # | Error | Fix (in `scripts/build-concord-ohos.sh`) |
| --- | --- | --- |
| 1 | `rquickjs-sys` bindgen: `quickjs.h:31:10: fatal error: 'stdio.h' file not found` | `BINDGEN_EXTRA_CLANG_ARGS_aarch64_unknown_linux_ohos` with NDK `--sysroot` + `-I.../sysroot/usr/include` |
| 2 | `boring-sys` bindgen: `openssl/base.h:25:10: fatal error: 'stdlib.h' file not found` | `BORING_BSSL_SYSROOT=$SDK_NATIVE/sysroot` (adds `--sysroot` to boring-sys bindgen and `CMAKE_SYSROOT` to its cmake), plus global `BINDGEN_EXTRA_CLANG_ARGS` |
| 3 | final link `ld.lld: error: unable to find library -lstdc++` | `core/linklibs/libstdc++.so -> $SDK_NATIVE/llvm/lib/aarch64-linux-ohos/libc++_shared.so` and `-L native=core/linklibs` in `CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_RUSTFLAGS` |
| 4 | final link `ld.lld: error: undefined symbol: aws_lc_0_47_0_EVP_PKEY_CTX_new` (and ~100 more `aws_lc_0_47_0_*`) | **NOT fixed** — see below |

## Remaining failure (#4)

- All crates compile: `concord-embed`, `concord-engine`, `concord-ohos` … `Finished` is never reached
  because the final cdylib link (`-Wl,-z,defs`) fails on `aws_lc_0_47_0_*` symbols referenced from
  `aws_lc_rs` (used by `rustls`/`quinn`/`russh`/`rcgen`).
- `aws-lc-sys 0.47.0`'s build script does emit
  `cargo:rustc-link-lib=static=aws_lc_0_47_0_crypto` and produces
  `target/aarch64-unknown-linux-ohos/release/build/aws-lc-sys/<hash>/out/build/artifacts/libaws_lc_0_47_0_crypto.a`
  (367 members), but `nm -g --defined-only` on that archive reports **0 defined `aws_lc_0_47_0_*`
  symbols** (only undefined `U aws_lc_0_47_0_*` references inside members), i.e. the aws-lc C build
  for `aarch64-unknown-linux-ohos` completed without producing the compiled objects (likely the
  CMake build for this target needs extra flags, e.g. `-DOPENSSL_NO_ASM`/`AWS_LC_SYS_NO_ASM=1`
  and/or `CMAKE_SYSTEM_PROCESSOR=aarch64` pointing at the OHOS toolchain). Untouched: the
  timebox for the core build (10 min) ran out.
- Note `rustc` did not even pass `-laws_lc_0_47_0_crypto` to the linker in the failed line, which
  is consistent with an empty/arch-incompatible archive being rejected.

### Next steps (for whoever picks this up)

1. Re-run `cargo build --release -p concord-ohos --target aarch64-unknown-linux-ohos -vv` and check
   the `aws-lc-sys` CMake step: try `AWS_LC_SYS_NO_ASM=1` (pure C fallback avoids the aarch64
   perlasm path), or pass `CMAKE_SYSTEM_NAME=Linux`/`CMAKE_SYSTEM_PROCESSOR=aarch64` via
   `CMAKE_TOOLCHAIN_FILE_aarch64_unknown_linux_ohos` so CMake does not treat OHOS as the host.
2. Alternatively enable `boring-sys` as the provider if a feature flag exists, or check
   `core/concord/vendor/` for the patched `aws-lc` that upstream builds on its CI.
3. Verify the result: `file entry/libs/arm64-v8a/libconcord.so` must say
   `ELF 64-bit LSB shared object, ARM aarch64` and `llvm-nm -D --defined-only` must export
   `concord_start`, `concord_set_platform_host`, `concord_listen`, `concord_listen_stop`,
   `concord_adopt_fd`.
4. Then re-run `bash scripts/build-native-bridge.sh` (it auto-detects `libconcord.so` and defines
   `FLCLASH_HAVE_CONCORD=1`) and `bash scripts/build-hap.sh`.

## Artifacts produced in this timebox

- `entry/libs/arm64-v8a/libconcordbridge.so` (22 KB, ARM aarch64 ELF, **stub** build: no core linked)
- `entry/libs/arm64-v8a/libc++_shared.so` (from the OHOS NDK, 1.2 MB)
- `entry/build/default/outputs/default/entry-default-unsigned.hap` (signed: none — no signing profile)
- No `entry/libs/arm64-v8a/libconcord.so`.
