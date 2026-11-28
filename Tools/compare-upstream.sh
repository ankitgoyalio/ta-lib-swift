#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
upstream=$(CDPATH='' cd -- "${1:-$root/.build/upstream}" && pwd)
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
    driver=src/tools/ta_regtest/test_codegen.c
    git -C "$upstream" show "HEAD:$driver" > "$staging/$driver"
    (cd "$staging" && patch -F 0 -p1 < "$adapter")
    cp "$adapter" "$staging/.swift-patch"
fi
cmake -S "$staging" -B "$build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF
cmake --build "$build" --target ta_regtest --parallel

swift build --package-path "$root/Tools/Regression" --scratch-path "$root/.build/swift-regression" -c release
swift_bin=$(swift build --package-path "$root/Tools/Regression" --scratch-path "$root/.build/swift-regression" \
    -c release --show-bin-path)
cp "$swift_bin/SwiftServer" "$build/bin/ta_codegen_serve_swift"
cc -O2 -ffp-contract=off -I "$staging/include" -I "$staging/src/tools/ta_regtest" \
    "$root/Tools/Regression/reference.c" "$root/Tools/Regression/ema_reference.c" \
    "$root/Tools/Regression/cdldoji_reference.c" "$root/Tools/Regression/macd_reference.c" \
    "$build/libta-lib.a" -o "$build/bin/ta_swift_reference"

cd "$build/bin"
for function in SMA EMA CDLDOJI MACD; do
    ./ta_regtest --codegen --language=swift --function="$function" --seed=42
done
