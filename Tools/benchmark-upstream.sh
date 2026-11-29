#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
[ "$#" -le 1 ] || { printf 'Usage: %s [pinned upstream checkout]\n' "$0" >&2; exit 2; }
[ "$(uname -s):$(uname -m)" = Darwin:arm64 ] || { printf 'Run this benchmark on Apple silicon macOS.\n' >&2; exit 1; }

checkout=$(CDPATH='' cd -- "${1:-$root/.build/upstream}" && pwd)
revision=$(cat "$root/Tools/upstream-revision")
[ "$(git -C "$checkout" rev-parse HEAD)" = "$revision" ] || {
    printf 'Expected upstream TA-Lib at %s\n' "$revision" >&2
    exit 1
}

work=$(mktemp -d "${TMPDIR:-/tmp}/ta-swift-benchmark.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/source"
git -C "$checkout" archive HEAD | tar -xf - -C "$work/source"
cmake -S "$work/source" -B "$work/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF >&2
cmake --build "$work/build" --target ta-lib-static --parallel >&2
cc -O3 -ffp-contract=off -I "$work/source/include" "$root/Tools/Regression/benchmark.c" \
    "$work/build/libta-lib.a" -o "$work/c-benchmark"
swift_scratch="$root/.build/swift-benchmark"
swift build --package-path "$root/Tools/Regression" --scratch-path "$swift_scratch" -c release --product SwiftBenchmark >&2
swift_bin=$(swift build --package-path "$root/Tools/Regression" --scratch-path "$swift_scratch" -c release --show-bin-path)

"$work/c-benchmark" > "$work/c.tsv"
"$swift_bin/SwiftBenchmark" > "$work/swift.tsv"
cut -f 2-6 "$work/c.tsv" > "$work/c-results"
cut -f 2-6 "$work/swift.tsv" > "$work/swift-results"
diff -u "$work/c-results" "$work/swift-results"

printf 'language\tfunction\toperation\toffset\tcount\tfingerprint\tmedian_ns/bar\tmin_ns/bar\tmax_ns/bar\n'
cat "$work/c.tsv" "$work/swift.tsv"
