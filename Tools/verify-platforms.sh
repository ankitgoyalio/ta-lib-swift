#!/bin/sh
set -eu

usage() {
    printf 'Usage: %s macos [upstream-checkout] | macos-tag VERSION | ios-device | ios-simulator SIMULATOR_UDID\n' "$0" >&2
    exit 2
}

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

check_manifest() {
    manifest="$workspace/manifest.json"
    xcrun swift package --package-path "$workspace/ta-lib-swift" dump-package > "$manifest"
    tools_version=$(plutil -extract toolsVersion._version raw -o - "$manifest")
    [ "$tools_version" = 6.0.0 ] || fail "Expected Swift tools 6.0, found $tools_version."

    index=0
    ios_version=
    macos_version=
    while platform=$(plutil -extract "platforms.$index.platformName" raw -o - "$manifest" 2>/dev/null); do
        case "$platform" in
            ios) ios_version=$(plutil -extract "platforms.$index.version" raw -o - "$manifest") ;;
            macos) macos_version=$(plutil -extract "platforms.$index.version" raw -o - "$manifest") ;;
        esac
        index=$((index + 1))
    done
    [ "$ios_version" = 16.0 ] || fail "Expected iOS 16.0 in Package.swift, found ${ios_version:-no baseline}."
    [ "$macos_version" = 13.0 ] || fail "Expected macOS 13.0 in Package.swift, found ${macos_version:-no baseline}."
}

prepare_consumer() {
    workspace=$(mktemp -d "$build_root/consumer.XXXXXX")
    trap 'rm -rf -- "$workspace"' EXIT
    trap 'exit 1' HUP INT TERM
    consumer="$workspace/PlatformConsumer"
    mkdir "$consumer"
    cp -R "$root/Tools/PlatformConsumer/Package.swift" "$root/Tools/PlatformConsumer/Sources" "$consumer"
    if [ "$#" -eq 1 ]; then
        sed -i '' "s|.package(path: \"../ta-lib-swift\")|.package(url: \"https://github.com/ankitgoyalio/ta-lib-swift.git\", exact: \"$1\")|" \
            "$consumer/Package.swift"
        return
    fi
    mkdir "$workspace/ta-lib-swift"
    cp -R "$root/Package.swift" "$root/Sources" "$workspace/ta-lib-swift"
    check_manifest
}

check_binary() {
    binary=$1
    platform=$2
    minimum=$3
    build_version=$(xcrun vtool -arch arm64 -show-build "$binary")
    printf '%s\n' "$build_version" | awk -v platform="$platform" -v minimum="$minimum" '
        $1 == "platform" { build_platform = $2 }
        $1 == "minos" && build_platform == platform && $2 == minimum { matched = 1 }
        END { exit !matched }
    ' || fail "Expected an arm64 $platform $minimum deployment target in $binary."
    printf 'Verified arm64 %s %s deployment target.\n' "$platform" "$minimum"
}

case "${1:-}" in
    macos) [ "$#" -le 2 ] || usage ;;
    macos-tag)
        [ "$#" -eq 2 ] || usage
        case "$2" in *[!0-9.]*) usage ;; esac
        printf '%s\n' "$2" | grep -Eq '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' || usage
        ;;
    ios-device) [ "$#" -eq 1 ] || usage ;;
    ios-simulator) [ "$#" -eq 2 ] && [ -n "$2" ] || usage ;;
    *) usage ;;
esac

[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] ||
    fail 'Run platform verification on Apple silicon macOS.'

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
build_root="$root/.build/verify-platforms"
mkdir -p "$build_root"

case "$1" in
    macos|macos-tag)
        if [ "$1" = macos-tag ]; then
            prepare_consumer "$2"
        else
            prepare_consumer
        fi
        xcrun swift build --package-path "$consumer" --disable-dependency-cache
        bin_dir=$(xcrun swift build --package-path "$consumer" --show-bin-path)
        check_binary "$bin_dir/PlatformConsumer" MACOS 13.0
        "$bin_dir/PlatformConsumer"

        if [ "$1" = macos ]; then
            xcrun swift test --package-path "$root" --scratch-path "$build_root/macos-tests"
            "$root/Tools/compare-upstream.sh" "${2:-$root/.build/upstream}"
        fi
        ;;
    ios-device)
        prepare_consumer
        (
            cd "$consumer"
            xcodebuild -scheme PlatformConsumer -configuration Debug \
                -destination 'generic/platform=iOS' -derivedDataPath "$workspace/device" \
                CODE_SIGNING_ALLOWED=NO build
        )
        check_binary "$workspace/device/Build/Products/Debug-iphoneos/PlatformConsumer" IOS 16.0
        ;;
    ios-simulator)
        cd "$root"
        xcodebuild -scheme ta-lib-swift -destination "platform=iOS Simulator,id=$2" \
            -derivedDataPath "$build_root/ios-simulator" test
        ;;
esac
