#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
checkout="$root/.build/upstream"
case "${1:-}" in
    ""|--*) ;;
    *) checkout=$1; shift ;;
esac
slice=
if [ "${1:-}" = --slice ]; then
    slice=${2:?missing slice number}
    shift 2
fi
if [ "$#" -ne 0 ]; then
    printf 'Usage: %s [upstream checkout] [--slice issue]\n' "$0" >&2
    exit 2
fi
functions=$(awk -v slice="$slice" 'slice == "" || $1 == slice { print $2 }' "$root/Tools/Regression/functions.txt")
if [ -z "$functions" ]; then
    printf 'No registered functions for slice %s\n' "$slice" >&2
    exit 2
fi
upstream=$(CDPATH='' cd -- "$checkout" && pwd)
revision=$(cat "$root/Tools/upstream-revision")
if [ "$(git -C "$upstream" rev-parse HEAD)" != "$revision" ]; then
    printf 'Expected upstream TA-Lib at %s\n' "$revision" >&2
    exit 1
fi

# Keep the reference checkout intact. Apply only the Swift harness registration
# to a local source copy and build the exact C reference into the driver.
staging="$root/.build/upstream-swift-source"
build="$root/.build/upstream-swift-build"
if [ ! -f "$staging/.pinned-revision" ]; then
    mkdir -p "$staging"
    git -C "$upstream" archive HEAD | tar -xf - -C "$staging"
    printf '%s\n' "$revision" > "$staging/.pinned-revision"
fi
if [ "$(cat "$staging/.pinned-revision")" != "$revision" ]; then
    printf 'Remove the old reference copy at %s before changing the pin.\n' "$staging" >&2
    exit 1
fi
adapter="$root/Tools/Regression/upstream-swift.patch"
if ! cmp -s "$adapter" "$staging/.swift-patch"; then
    for driver in test_codegen.c ta_regtest.c server_verify.c server_verify.h ta_test_func/test_ibs.c; do
        file="src/tools/ta_regtest/$driver"
        git -C "$upstream" show "HEAD:$file" > "$staging/$file"
    done
    (cd "$staging" && patch -F 0 -p1 < "$adapter")
    cp "$adapter" "$staging/.swift-patch"
fi
cmake -S "$staging" -B "$build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF
cmake --build "$build" --target ta_regtest --parallel

swift build --package-path "$root/Tools/Regression" --scratch-path "$root/.build/swift-regression" -c release --product SwiftServer
swift_bin=$(swift build --package-path "$root/Tools/Regression" --scratch-path "$root/.build/swift-regression" \
    -c release --show-bin-path)
cp "$swift_bin/SwiftServer" "$build/bin/ta_codegen_serve_swift.new"
mv -f "$build/bin/ta_codegen_serve_swift.new" "$build/bin/ta_codegen_serve_swift"
cc -O2 -ffp-contract=off -I "$staging/include" -I "$staging/src/tools/ta_regtest" \
    "$root/Tools/Regression/reference.c" "$root/Tools/Regression/ema_reference.c" \
    "$root/Tools/Regression/cdldoji_reference.c" "$root/Tools/Regression/macd_reference.c" \
    "$root/Tools/Regression/metadata_reference.c" "$build/libta-lib.a" -o "$build/bin/ta_swift_reference.new"
mv -f "$build/bin/ta_swift_reference.new" "$build/bin/ta_swift_reference"

cd "$build/bin"
if [ -z "$slice" ]; then
    request=$(printf '%s\n' "$functions" | awk '
        BEGIN { printf "{\"method\":\"catalog_reconcile\",\"params\":{\"functions\":[" }
        { printf "%s\"%s\"", (NR == 1 ? "" : ","), $0 }
        END { print "]}}" }
    ')
    reconciliation=$(printf '%s\n' "$request" | ./ta_codegen_serve_swift)
    if [ "$reconciliation" != '{"functions":237,"retCode":0,"streams":237}' ]; then
        printf 'Full catalog reconciliation failed: %s\n' "$reconciliation" >&2
        exit 1
    fi
    printf 'Reconciled 237 public TA Functions and streaming adapters against the pinned C catalog.\n'
    behavior=$(printf '%s\n' '{"method":"shared_behavior","params":{}}' | ./ta_codegen_serve_swift)
    if [ "$behavior" != '{"retCode":0}' ]; then
        printf 'Shared Swift behavior assertions failed: %s\n' "$behavior" >&2
        exit 1
    fi
    printf 'Passed the signed-zero DIV and non-finite optional parameter assertions.\n'
    ./ta_regtest --xlang-hash --language=swift --seed=42
    ./ta_regtest --codegen --language=swift --seed=42
else
    for function in $functions; do
        metadata=$(printf '{"method":"catalog_metadata","params":{"funcName":"%s"}}\n' "$function" | ./ta_codegen_serve_swift)
        expected=$(printf '{"identifier":"%s","retCode":0}' "$function")
        if [ "$metadata" != "$expected" ]; then
            printf 'Metadata comparison failed for %s: %s\n' "$function" "$metadata" >&2
            exit 1
        fi
    done
    filter=$(printf '%s\n' "$functions" | paste -sd ',' -)
    ./ta_regtest --codegen --language=swift --function="$filter" --seed=42
fi

candles=$(printf '%s\n' "$functions" | awk '/^CDL/')
if [ -n "$candles" ]; then
    # Selected canonical identifiers are separate arguments.
    # shellcheck disable=SC2086
    python3 "$root/Tools/Regression/compare-candle-scenarios.py" \
        "$staging" "$build/libta-lib.a" "$build/bin/ta_codegen_serve_swift" $candles
fi
