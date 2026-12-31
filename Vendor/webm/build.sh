#!/bin/bash
# Rebuilds libmaniaicwebm.dylib: Google's libvpx (only its VP9 encoder), Xiph's libopus, and the small wrapper beside this file.
# Needs only the Command Line Tools and git. VERSIONS names libvpx by its commit and libopus by its archive's SHA-256.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
read -r _ _ vpx < <(grep '^libvpx ' "$here/VERSIONS")
read -r _ opus sum < <(grep '^libopus ' "$here/VERSIONS")
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
export MACOSX_DEPLOYMENT_TARGET=26.0
flags="-ffile-prefix-map=$work=."; cores="$(sysctl -n hw.ncpu)"

git init -q "$work/vpx"; cd "$work/vpx"
git fetch -q --depth 1 https://chromium.googlesource.com/webm/libvpx "$vpx"; git checkout -q FETCH_HEAD
mkdir "$work/build"; cd "$work/build"
../vpx/configure --target=arm64-darwin25-gcc --enable-pic --disable-vp8 --disable-vp9-decoder --disable-examples --disable-tools --disable-docs --disable-unit-tests --disable-webm-io --disable-libyuv --extra-cflags="$flags" > /dev/null
make -j"$cores" > /dev/null

cd "$work"; curl -sfLO "https://downloads.xiph.org/releases/opus/opus-$opus.tar.gz"
echo "$sum  opus-$opus.tar.gz" | shasum -a 256 -c - > /dev/null
tar xzf "opus-$opus.tar.gz"; cd "opus-$opus"
./configure --quiet --disable-shared --enable-static --with-pic --disable-doc --disable-extra-programs CFLAGS="-O3 $flags" > /dev/null
make -j"$cores" > /dev/null 2>&1

clang -O3 -arch arm64 -fvisibility=hidden $flags -ffile-prefix-map="$here=." -I"$work/vpx" -I"$work/build" -Iinclude -dynamiclib -Wall -Werror -Wl,-dead_strip -Wl,-exported_symbol,_mvp9_* -Wl,-exported_symbol,_mopus_* -install_name @rpath/libmaniaicwebm.dylib -o "$here/libmaniaicwebm.dylib" "$here/maniaic_webm.c" "$work/build/libvpx.a" .libs/libopus.a
strip -x "$here/libmaniaicwebm.dylib"; codesign --force --sign - "$here/libmaniaicwebm.dylib"
{ echo "libvpx"; echo; cat "$work/vpx/LICENSE"; echo; cat "$work/vpx/PATENTS"; echo; echo "libopus"; echo; cat COPYING; } > "$here/LICENSE"
echo "Built $here/libmaniaicwebm.dylib"
