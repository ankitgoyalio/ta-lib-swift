#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
checkout="$root/.build/upstream"
case "${1:-}" in
    ""|--*) ;;
    *) checkout=$1; shift ;;
esac
check=false
slice=
while [ "$#" -gt 0 ]; do
    case "$1" in
        --check) check=true; shift ;;
        --slice) slice=${2:?missing slice number}; shift 2 ;;
        *) printf 'Usage: %s [upstream checkout] [--check | --slice issue]\n' "$0" >&2; exit 2 ;;
    esac
done
if [ "$check" = true ] && [ -n "$slice" ]; then
    printf '%s\n' '--check verifies the entire manifest union' >&2
    exit 2
fi
upstream=$(CDPATH='' cd -- "$checkout" && pwd)
revision=$(cat "$root/Tools/upstream-revision")
if [ "$(git -C "$upstream" rev-parse HEAD)" != "$revision" ]; then
    printf 'Expected upstream TA-Lib at %s\n' "$revision" >&2
    exit 1
fi

staging=$(mktemp -d "${TMPDIR:-/tmp}/ta-swift-codegen.XXXXXXXX")
trap 'rm -rf "$staging"' EXIT
git -C "$upstream" archive HEAD ta_codegen/generator ta_codegen/input rust-toolchain.toml | tar -xf - -C "$staging"
cp -R "$root/Tools/Codegen/." "$staging/ta_codegen/generator/examples/"
export CARGO_TARGET_DIR="$root/.build/swift-codegen"
mkdir "$staging/output"
cd "$staging/ta_codegen/generator"
cargo run --quiet --locked --example swift_codegen -- "$staging/ta_codegen/input" "$revision" \
    "$root/Tools/Codegen" "$staging/output" ${slice:+"$slice"}

materialize() {
    if [ "$check" = true ]; then
        diff -u "$2" "$1"
    else
        mkdir -p "${2%/*}"
        cp "$1" "$2"
    fi
}

generated="$root/Sources/TALib/Generated"
if [ "$check" = true ]; then
    find "$generated" -name '*.swift' -type f -print > "$staging/checked-in-files"
    while IFS= read -r file; do
        if [ ! -f "$staging/output/Generated/${file#"$generated/"}" ]; then
            printf 'Stale generated file: %s\n' "$file" >&2
            exit 1
        fi
    done < "$staging/checked-in-files"
fi
find "$staging/output/Generated" -name '*.swift' -type f -print > "$staging/generated-files"
while IFS= read -r file; do
    materialize "$file" "$generated/${file#"$staging/output/Generated/"}"
done < "$staging/generated-files"
materialize "$staging/output/StreamRegistration.swift" "$root/Tools/Regression/Sources/SwiftServer/StreamRegistration.swift"
materialize "$staging/output/functions.txt" "$root/Tools/Regression/functions.txt"
materialize "$staging/output/stream_registration.inc" "$root/Tools/Regression/stream_registration.inc"
