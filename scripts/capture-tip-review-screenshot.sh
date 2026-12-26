#!/bin/bash
# Run capture-app-store-screenshots.sh first, so its Debug app is installed.
# Captures real StoreKit test products without buying anything or shipping test code.
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"
device="${1:-}"
output="${2:-$repo_root/build/app-store-screenshots/review/tip-jar.png}"
bundle_id="dev.taltrums.bodvod"
if [[ -z "$device" ]]; then
    device="$(xcrun simctl list devices booted --json | python3 -c 'import json,sys; ds=[d["udid"] for rows in json.load(sys.stdin)["devices"].values() for d in rows if d["state"]=="Booted"]; sys.exit("Pass a simulator UDID when multiple or no devices are booted.") if len(ds)!=1 else print(ds[0])')"
fi

sdk_path="$(xcrun --sdk iphonesimulator --show-sdk-path)"
developer_path="$(xcode-select -p)"
test_frameworks="$developer_path/Platforms/iPhoneSimulator.platform/Developer/Library/Frameworks"
test_private_frameworks="$developer_path/Platforms/iPhoneSimulator.platform/Developer/Library/PrivateFrameworks"
helper="$repo_root/build/TipReview/libStoreKitScreenshotSession.dylib"
mkdir -p "$(dirname "$helper")" "$(dirname "$output")"

xcrun --sdk iphonesimulator clang -dynamiclib -fobjc-arc \
    -target arm64-apple-ios17.0-simulator -isysroot "$sdk_path" \
    -F "$sdk_path/Developer/Library/Frameworks" -F "$test_frameworks" \
    -framework Foundation -framework StoreKitTest -framework XCTest \
    "-Wl,-rpath,$test_frameworks" \
    scripts/StoreKitScreenshotSession.m -o "$helper"

cleanup() {
    xcrun simctl terminate "$device" "$bundle_id" >/dev/null 2>&1 || true
    xcrun simctl status_bar "$device" clear >/dev/null 2>&1 || true
}
trap cleanup EXIT
xcrun simctl status_bar "$device" override --time '9:41' \
    --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100
capture() {
    local destination="$1"
    shift
    local container status
    container="$(xcrun simctl get_app_container "$device" "$bundle_id" data)"
    rm -f "$container/tmp/bodvod-storekit-screenshot-status.txt"

    SIMCTL_CHILD_DYLD_FRAMEWORK_PATH="$test_frameworks:$test_private_frameworks" \
    SIMCTL_CHILD_DYLD_INSERT_LIBRARIES="$helper" \
    SIMCTL_CHILD_BODVOD_STOREKIT_CONFIG="$repo_root/Apps/BodVodIOS/TipJar.storekit" \
        xcrun simctl launch --terminate-running-process "$device" "$bundle_id" \
        --screenshots --reset-screenshots --screenshot-screen tipjar -appTheme midnight "$@"

    container="$(xcrun simctl get_app_container "$device" "$bundle_id" data)"
    status="$container/tmp/bodvod-storekit-screenshot-status.txt"
    for attempt in {1..30}; do
        if [[ -f "$status" ]]; then break; fi
        sleep 1
    done
    if [[ ! -f "$status" ]] || [[ "$(cat "$status")" != *'configured successfully'* ]]; then
        [[ ! -f "$status" ]] || cat "$status" >&2
        printf '%s\n' 'StoreKit test products did not initialize; no review screenshot saved.' >&2
        return 1
    fi
    # The session starts before the app; allow product loading and sheet presentation.
    sleep 5
    xcrun simctl io "$device" screenshot "$destination"
    printf 'Saved %s\n' "$destination"
}

capture "$output"
capture "$(dirname "$output")/custom-tip.png" --screenshot-custom-tip
