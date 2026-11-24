#!/bin/bash
# Capture App Store screenshots on a 6.3" Dynamic Island iPhone simulator (1206 × 2622).
# Needs Xcode 26+. Output: build/screenshots/*.png
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="$PWD/build/screenshots"
DERIVED="$PWD/build/screenshots-derived"
BUNDLE=com.mihaivasiu.nyocker
rm -rf "$OUT" && mkdir -p "$OUT"

# Run a command with a time limit (macOS has no `timeout`): limit SECONDS cmd…
limit() { local t=$1; shift; perl -e 'alarm shift; exec @ARGV' "$t" "$@"; }

# Newest 6.3" Pro model this Xcode ships (iPhone 17 Pro, else 16 Pro).
DEVICE_TYPE=$(xcrun simctl list devicetypes | grep -oE 'com\.apple\.CoreSimulator\.SimDeviceType\.iPhone-1[6-9]-Pro\b' | sort -V | tail -1)
RUNTIME=$(xcrun simctl list runtimes | grep -oE 'com\.apple\.CoreSimulator\.SimRuntime\.iOS-[0-9]+(-[0-9]+)*' | sort -V | tail -1)
echo "▸ $DEVICE_TYPE on $RUNTIME"
UDID=$(xcrun simctl create nyocker-shots "$DEVICE_TYPE" "$RUNTIME")
trap 'rc=$?; xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true; xcrun simctl delete "$UDID" >/dev/null 2>&1 || true; exit $rc' EXIT
echo "▸ Booting ${UDID}…"
xcrun simctl boot "$UDID"
limit 300 xcrun simctl bootstatus "$UDID" || echo "  (bootstatus gave up; continuing — the build step waits for the simulator)"

echo "▸ Building (Debug, so -NyockerTab can open each tab)…"
xcodebuild -project Nyocker.xcodeproj -scheme Nyocker -configuration Debug \
  -destination "id=$UDID" -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO -quiet build
APP=$(ls -d "$DERIVED"/Build/Products/Debug-iphonesimulator/*.app | head -1)
echo "▸ Installing $APP"
limit 120 xcrun simctl install "$UDID" "$APP"

# Clean status bar, location in Józsefváros, no permission prompt.
echo "▸ Preparing simulator"
limit 60 xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
limit 60 xcrun simctl privacy "$UDID" grant location "$BUNDLE"
limit 60 xcrun simctl location "$UDID" set 47.4925,19.0745 || true

shot() { # name [launch args…]
  local name=$1; shift
  echo "  ▸ $name"
  limit 30 xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
  limit 60 xcrun simctl launch "$UDID" "$BUNDLE" "$@" >/dev/null
  sleep 12   # let map tiles, photos and feeds load
  limit 60 xcrun simctl io "$UDID" screenshot --type=png "$OUT/$name.png"
  echo "  ✓ $name"
}

shot 1-start
shot 2-map    -NyockerTab map
shot 3-events -NyockerTab events
shot 4-news   -NyockerTab news
shot 5-radio  -NyockerTab radio

sips -g pixelWidth -g pixelHeight "$OUT"/*.png | grep pixel | sort -u
echo "✓ Screenshots in $OUT"
