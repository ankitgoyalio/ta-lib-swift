#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
upstream=$(CDPATH='' cd -- "${1:-$root/.build/upstream}" && pwd)
revision=$(cat "$root/Tools/upstream-revision")
if [ "$(git -C "$upstream" rev-parse HEAD)" != "$revision" ]; then
    printf 'Expected upstream TA-Lib at %s\n' "$revision" >&2
    exit 1
fi

# Stage the extension alongside the upstream examples so it uses the pinned
# Cargo lockfile, C parser, IR and streaming analyzer.
staging=$(mktemp -d "${TMPDIR:-/tmp}/ta-swift-codegen.XXXXXXXX")
trap 'rm -rf "$staging"' EXIT
git -C "$upstream" archive HEAD ta_codegen/generator ta_codegen/input/sma rust-toolchain.toml | tar -xf - -C "$staging"
cp -R "$root/Tools/Codegen/." "$staging/ta_codegen/generator/examples/"
export CARGO_TARGET_DIR="$root/.build/swift-codegen"
cd "$staging/ta_codegen/generator"
cargo run --locked --example swift_codegen -- "$staging/ta_codegen/input" "$revision" > "$staging/SMA.swift"
target="$root/Sources/TALib/Generated/SMA.swift"
case "${2:-}" in
    "") cp "$staging/SMA.swift" "$target" ;;
    --check) diff -u "$target" "$staging/SMA.swift" ;;
    *) printf 'Usage: %s [upstream checkout] [--check]\n' "$0" >&2; exit 2 ;;
esac
