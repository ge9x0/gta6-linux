#!/bin/bash
# Builds GE-Proton11-7's wineserver with the view-tree patch (CachyOS/wine-cachyos PR 50,
# commit fd66dbca8eb0 by ajsem1337; upstream bug https://bugs.winehq.org/show_bug.cgi?id=60868)
# and installs it into a COPY of GE-Proton11-7 named GE-Proton11-7-tree. The original is not touched.
# Here: wineserver went from ~75% of a core to ~1% while the game runs.
# Needs: git, gh (or curl), gcc, flex, bison, autoconf, automake, patch, python3, perl.
# Usage: tools/build-wineserver.sh <work-dir>
set -e
W=${1:?work dir}; mkdir -p "$W"; cd "$W"
C=$HOME/.local/share/Steam/compatibilitytools.d
[ -d ge ] || git clone --depth 1 --branch GE-Proton11-7 https://github.com/GloriousEggroll/proton-ge-custom.git ge
cd ge
fetch() { # <dir> <url> <sha> : one commit of a submodule
  [ -e "$1/.git" ] && return; rm -rf "$1"; mkdir -p "$1"
  (cd "$1" && git init -q && git remote add origin "$2" && git fetch -q --depth 2 origin "$3" && git checkout -q FETCH_HEAD)
}
fetch wine https://github.com/ValveSoftware/wine 46b29104e3741fe23bf5e2547196a253aab88c89
fetch wine-staging https://github.com/wine-staging/wine-staging 6cc805ea57132eeaf44764e9213823c9b8d0d300
(cd wine && git fetch -q --depth 2 origin e813ca5771658b00875924ab88d525322e50d39f)
# GE's own wine patching (the wine part of patches/protonprep-valve-staging.sh: its lines 1-17 and 89-474)
bash -c "$(sed -n 1,17p patches/protonprep-valve-staging.sh; sed -n 89,474p patches/protonprep-valve-staging.sh)" > ../prep.log 2>&1
! grep -q FAILED ../prep.log || { echo "GE patches failed, see $W/prep.log"; exit 1; }
cd wine
curl -sL https://github.com/ajsem1337/wine-cachyos/commit/fd66dbca8eb0.patch | git apply
autoreconf -fi; python3 dlls/winevulkan/make_vulkan; tools/make_requests; tools/make_specfiles
mkdir -p ../../build && cd ../../build
../ge/wine/configure --enable-win64 --without-x --without-freetype --without-gstreamer --without-wayland \
  --without-vulkan --without-opengl --without-alsa --without-pulse --without-cups --without-sane --without-gphoto \
  --without-v4l2 --without-usb --without-pcap --without-krb5 --without-gssapi --without-netapi --without-capi \
  --without-dbus --without-fontconfig --without-gnutls --without-sdl --without-udev --without-unwind \
  --without-xinerama --without-mingw > configure.log
make -j"$(nproc)" server/wineserver
[ -d "$C/GE-Proton11-7-tree" ] || cp -a --reflink=auto "$C/GE-Proton11-7-x86_64" "$C/GE-Proton11-7-tree"
cp server/wineserver "$C/GE-Proton11-7-tree/files/bin/wineserver"
echo "done: set PROTON=$C/GE-Proton11-7-tree in config.sh"
