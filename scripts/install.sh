#!/usr/bin/env bash
#
# Rebuild Verus and put it on the phone.
#
# This exists because a free Apple ID signs an app for seven days and then
# iOS revokes it. Until the Developer Program is paid for, the app has to be
# reinstalled roughly weekly, and the difference between that being a chore
# and being a conversation is this file.
#
#     ./scripts/install.sh
#
# Plug the phone in first, unlock it, and trust the computer if asked.

set -euo pipefail
cd "$(dirname "$0")/.."

TEAM="${VERUS_DEVELOPMENT_TEAM:-TR52CX8437}"
DEVICE="${VERUS_DEVICE_UDID:-00008130-0008146100698D3A}"
BUNDLE="com.nyansapolabs.verus"

echo "▸ checking for the phone"
if ! xcrun devicectl list devices 2>/dev/null | grep -q "$DEVICE.*connected"; then
    echo "✗ phone not reachable."
    echo "  Plug it in with a cable, unlock it, and tap Trust if asked."
    xcrun devicectl list devices 2>/dev/null | grep -i "physical" || true
    exit 1
fi

echo "▸ generating the project"
export VERUS_DEVELOPMENT_TEAM="$TEAM"
xcodegen generate >/dev/null

echo "▸ building (a minute or two)"
xcodebuild build \
    -project Verus.xcodeproj \
    -scheme Verus \
    -destination "id=$DEVICE" \
    -derivedDataPath .build-device \
    -allowProvisioningUpdates \
    -quiet

APP=.build-device/Build/Products/Debug-iphoneos/Verus.app

echo "▸ installing"
xcrun devicectl device install app --device "$DEVICE" "$APP" >/dev/null

echo "▸ launching"
xcrun devicectl device process launch --device "$DEVICE" "$BUNDLE" >/dev/null

# The date that matters: when iOS will revoke this build.
EXPIRY=$(security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null \
    | plutil -extract ExpirationDate raw -o - - 2>/dev/null || echo "unknown")

echo
echo "✓ Verus is on your phone."
echo "  This build stops working on ${EXPIRY%T*} — run this again before then."
