#!/usr/bin/env bash
set -euo pipefail

# Usage: scripts/capture-app-store-screenshots.sh [SIMULATOR_UDID] [OUTPUT_DIRECTORY]
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
device_id="${1:-}"
output_dir="${2:-$repo_root/build/app-store-screenshots}"
derived_data="$repo_root/build/Screenshots"
build_log="$repo_root/build/Screenshots-build.log"

if [[ -z "$device_id" ]]; then
    device_id="$(xcrun simctl list devices booted --json | python3 -c '
import json, sys
devices = [d for group in json.load(sys.stdin)["devices"].values()
           for d in group if d["state"] == "Booted" and "iPhone" in d["name"]]
if len(devices) != 1:
    sys.exit("Pass a simulator UDID, or boot exactly one iPhone simulator first.")
print(devices[0]["udid"])
')"
fi

mkdir -p "$output_dir/raw" "$output_dir/themes" "$repo_root/build"
xcrun simctl bootstatus "$device_id" -b
printf 'Building BodVod for simulator %s…\n' "$device_id"
if ! xcodebuild -project "$repo_root/BodVod.xcodeproj" -scheme BodVod \
    -configuration Debug -destination "id=$device_id" \
    -derivedDataPath "$derived_data" CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO build \
    >"$build_log" 2>&1; then
    tail -n 80 "$build_log" >&2
    exit 1
fi

app_path="$derived_data/Build/Products/Debug-iphonesimulator/BodVod.app"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Info.plist")"
xcrun simctl install "$device_id" "$app_path"
xcrun simctl status_bar "$device_id" override --time '9:41' \
    --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 \
    --batteryState discharging --batteryLevel 100
trap 'xcrun simctl status_bar "$device_id" clear >/dev/null 2>&1 || true' EXIT

capture() {
    local screen="$1" destination="$2" theme="${3:-midnight}" token app_data ready_file
    token="$(uuidgen)"
    xcrun simctl terminate "$device_id" "$bundle_id" >/dev/null 2>&1 || true
    xcrun simctl launch "$device_id" "$bundle_id" \
        --screenshots --reset-screenshots --screenshot-screen "$screen" \
        --screenshot-question --screenshot-offline-coach --screenshot-token "$token" \
        -appTheme "$theme" >/dev/null
    app_data="$(xcrun simctl get_app_container "$device_id" "$bundle_id" data)"
    ready_file="$app_data/tmp/bodvod-screenshot-ready.txt"
    for attempt in {1..60}; do
        if [[ -f "$ready_file" ]] && [[ "$(cat "$ready_file")" == "$token" ]]; then
            break
        fi
        sleep 1
    done
    if [[ ! -f "$ready_file" ]] || [[ "$(cat "$ready_file")" != "$token" ]]; then
        printf 'App did not finish preparing screenshot: %s\n' "$screen" >&2
        return 1
    fi
    sleep 2
    xcrun simctl io "$device_id" screenshot "$destination"
}

screens=(today explanation workout form progress chat character recovery history themes)
for index in "${!screens[@]}"; do
    printf -v filename '%02d-%s.png' "$((index + 1))" "${screens[$index]}"
    capture "${screens[$index]}" "$output_dir/raw/$filename"
done

themes=(midnight daylight match_phone awakened warbound golden_aura dusk_runner
        neon_district blossom tidewater monolith parchment eclipse)
for index in "${!themes[@]}"; do
    printf -v filename '%02d-%s.png' "$((index + 1))" "${themes[$index]}"
    capture today "$output_dir/themes/$filename" "${themes[$index]}"
done

printf '\nSaved 10 feature screenshots and 13 theme screenshots to:\n%s\n' "$output_dir"
sips -g pixelWidth -g pixelHeight "$output_dir/raw/01-today.png"
