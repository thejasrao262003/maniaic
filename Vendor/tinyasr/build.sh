#!/bin/bash
# Rebuilds libtinyasr.dylib from its own source. Only needed to move to a newer version. Needs Rust (rustup.rs) and git.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
commit="$(cat "$here/COMMIT")"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
git init -q "$work/src"; cd "$work/src"
git config remote.origin.url https://github.com/dkaraush/tinyasr.git
# The models in the repository are big and aren't needed here.
git config remote.origin.promisor true; git config remote.origin.partialclonefilter blob:none
git sparse-checkout set --no-cone /Cargo.toml /src/ /include/ /LICENSE
git fetch -q --depth 1 --filter=blob:none origin "$commit"; git checkout -q FETCH_HEAD
export MACOSX_DEPLOYMENT_TARGET=26.0
export RUSTFLAGS="--remap-path-prefix=$work=. --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=cargo --remap-path-prefix=${RUSTUP_HOME:-$HOME/.rustup}=rustup -C link-arg=-Wl,-install_name,@rpath/libtinyasr.dylib"
cargo rustc --release --features c-api --crate-type cdylib --target aarch64-apple-darwin
cp target/aarch64-apple-darwin/release/libtinyasr.dylib "$here/"
strip -x "$here/libtinyasr.dylib"; codesign --force --sign - "$here/libtinyasr.dylib"; cp LICENSE "$here/LICENSE"
echo "Built $here/libtinyasr.dylib from $commit"
