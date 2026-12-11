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
# devicectl reports "connected" over a cable and "available (paired)" when it
# is reachable over the network or has just been plugged in. Both can be
# installed to; only "unavailable" cannot. The first version of this check
# looked for "connected" alone and turned a working phone away.
if ! xcrun devicectl list devices 2>/dev/null \
    | grep "$DEVICE" | grep -qE "connected|available"; then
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
# A build signed with a free Apple ID will not launch until the certificate
# behind it is trusted on the phone, and the certificate changes whenever the
# profile is reissued — so this is a weekly step, not a one-off. The raw
# failure is forty lines of CoreDeviceError that say "Security" somewhere in
# the middle; this says what to tap instead.
if ! launch_output=$(xcrun devicectl device process launch \
        --device "$DEVICE" "$BUNDLE" 2>&1); then
    if grep -qi "explicitly trusted\|invalid code signature" <<<"$launch_output"; then
        echo
        echo "✗ Installed, but iOS will not run it until you trust the certificate:"
        echo
        echo "    Settings › General › VPN & Device Management"
        echo "    › Apple Development: $(security find-identity -v -p codesigning 2>/dev/null \
            | sed -n 's/.*"Apple Development: \(.*\) (.*/\1/p' | head -1)"
        echo "    › Trust"
        echo
        echo "  Then open Verus from the home screen. This comes back every time"
        echo "  the certificate is reissued."
        exit 1
    fi
    echo "✗ Could not launch it:"
    echo "$launch_output" | head -5
    exit 1
fi

# The date that matters: when iOS will revoke this build.
EXPIRY=$(security cms -D -i "$APP/embedded.mobileprovision" 2>/dev/null \
    | plutil -extract ExpirationDate raw -o - - 2>/dev/null || echo "unknown")

echo
echo "✓ Verus is on your phone."
echo "  This build stops working on ${EXPIRY%T*} — run this again before then."
