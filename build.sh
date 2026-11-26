#!/bin/bash
# Cross-builds VIctory for Windows (it runs under Proton) with clang-cl and an xwin SDK.
# Needs: rustup toolchain 1.98.1 with target x86_64-pc-windows-msvc, clang, lld, llvm (llvm-lib), xwin.
R=$(cd "$(dirname "$0")" && pwd); . "$R/config.sh" || exit 1
cd "$VIC_SRC" || exit 1
mkdir -p .cargo
cat > .cargo/config.toml <<T
[target.x86_64-pc-windows-msvc]
linker = "lld-link"
rustflags = ["-Ctarget-feature=+crt-static", "-Lnative=$XWIN/crt/lib/x86_64", "-Lnative=$XWIN/sdk/lib/um/x86_64", "-Lnative=$XWIN/sdk/lib/ucrt/x86_64"]
T
F="-imsvc $XWIN/crt/include -imsvc $XWIN/sdk/include/ucrt -imsvc $XWIN/sdk/include/um -imsvc $XWIN/sdk/include/shared -Wno-unknown-argument"
export CC_x86_64_pc_windows_msvc=clang-cl CXX_x86_64_pc_windows_msvc=clang-cl AR_x86_64_pc_windows_msvc=llvm-lib
export CFLAGS_x86_64_pc_windows_msvc="$F" CXXFLAGS_x86_64_pc_windows_msvc="$F"
nice cargo +1.98.1 build --profile diag -p victory --features diagnostics --bins --target x86_64-pc-windows-msvc
ls -la "$VBIN"
cc -O2 -shared -fPIC -o "$R/tools/anon-shim/libanon-shim.so" "$R/tools/anon-shim/shim.c" -ldl -lpthread && echo "shim built"
