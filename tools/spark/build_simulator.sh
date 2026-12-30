#!/bin/bash
# Builds the app and starts it in the iPhone simulator.
#
#     tools/spark/configure_network.py network.json --bundle-id com.example.sparkchat
#     tools/spark/build_simulator.sh
#
# The log is in build-input/spark-build.log.
set -euo pipefail
cd "$(dirname "$0")/../.."

CONFIGURATION=build-input/spark-configuration.json
if [ ! -f "$CONFIGURATION" ]; then
    echo "Run tools/spark/configure_network.py first." >&2
    exit 1
fi
BUNDLE_ID=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["bundle_id"])' "$CONFIGURATION")

python3 -u build-system/Make/Make.py --overrideXcodeVersion --cacheDir "$HOME/telegram-bazel-cache" \
    build --configurationPath "$CONFIGURATION" --xcodeManagedCodesigning --disableProvisioningProfiles \
    --buildNumber 1 --configuration debug_sim_arm64 --continueOnError 2>&1 | tee build-input/spark-build.log

if ! xcrun simctl list devices booted | grep -q Booted; then
    DEVICE=$(xcrun simctl list devices available | sed -nE 's/^ +iPhone .*\(([0-9A-F-]{36})\).*/\1/p' | head -1)
    if [ -z "$DEVICE" ]; then
        echo "There is no iPhone simulator. Add one in Xcode: Settings > Components." >&2
        exit 1
    fi
    xcrun simctl boot "$DEVICE"
fi
open -a Simulator

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
unzip -q -o bazel-bin/Telegram/Telegram.ipa -d "$STAGE"
# An app of the same version is not replaced, so its program would stay the old one.
xcrun simctl terminate booted "$BUNDLE_ID" 2>/dev/null || true
if INSTALLED=$(xcrun simctl get_app_container booted "$BUNDLE_ID" app 2>/dev/null) && [ -n "$INSTALLED" ]; then
    rm -rf "$INSTALLED"
    cp -Rp "$STAGE/Payload/Telegram.app" "$INSTALLED"
else
    xcrun simctl install booted "$STAGE/Payload/Telegram.app"
fi
xcrun simctl launch booted "$BUNDLE_ID"
