#!/bin/zsh
# Build Stardive and install it on the iPhone connected by cable.
# Set STARDIVE_DEVICE to the iPhone's hardware UDID:
#   xcrun devicectl list devices --hide-default-columns --columns Name UDID
set -e
cd "$(dirname "$0")/.."
DEVICE="${STARDIVE_DEVICE:?set STARDIVE_DEVICE to your iPhone's UDID}"
xcodegen generate >/dev/null
xcodebuild -project Stardive.xcodeproj -scheme Stardive -destination "id=$DEVICE" -derivedDataPath build \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build > /tmp/stardive_build.log 2>&1 \
  || { grep -E 'error:' /tmp/stardive_build.log | sort -u | head -20; exit 1; }
APP=build/Build/Products/Debug-iphoneos/Stardive.app
xcrun devicectl device install app --device "$DEVICE" "$APP" >/dev/null
xcrun devicectl device process launch --terminate-existing --device "$DEVICE" \
  "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")" >/dev/null
echo "Installed and launched Stardive."
