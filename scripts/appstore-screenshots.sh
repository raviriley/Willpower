#!/bin/bash
#
# appstore-screenshots.sh - Make the App Store screenshots for iPhone and iPad
#
# Usage: ./scripts/appstore-screenshots.sh
#
# Builds the iPhone app, opens its demo screens in two simulators, and puts each capture on a page
# with a caption. The images go to build/appstore/screenshots, which git ignores. The captions are in
# scripts/appstore-screenshots.swift, and the demo data is in WillpowerMobile/Demo.swift.
#
# The two simulators are called "Willpower Screenshots iPhone" and "Willpower Screenshots iPad".
# The script creates them on the first run, which takes a few minutes longer, and keeps them.
#

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_DIR/scripts/config.sh"

OUTPUT_DIR="$BUILD_DIR/appstore"
APP="$BUILD_DIR/ios/Build/Products/Debug-iphonesimulator/WillpowerMobile.app"
SCREENS=$(sed -nE 's/^    \("([a-z-]+)", .*/\1/p' "$PROJECT_DIR/scripts/appstore-screenshots.swift")

log_step "Building the iPhone app..."
xcodebuild build \
    -project "$PROJECT_DIR/Willpower.xcodeproj" \
    -scheme WillpowerMobile \
    -configuration Debug \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$BUILD_DIR/ios" \
    -quiet \
    CODE_SIGNING_ALLOWED=NO

rm -rf "$OUTPUT_DIR/captures" "$OUTPUT_DIR/screenshots"
mkdir -p "$OUTPUT_DIR/captures"

# App Store Connect takes the sizes of these two screens for every iPhone and iPad.
capture() {
    local device="$1" name="Willpower Screenshots $2" type="$3" id screen
    id=$(xcrun simctl list devices -j | jq -r --arg name "$name" '[.devices[][] | select(.name == $name and .isAvailable)][0].udid // empty')
    if [ -z "$id" ]; then
        log_step "Creating the simulator $name..."
        id=$(xcrun simctl create "$name" "$type")
        xcrun simctl bootstatus "$id" -b > /dev/null
        # Same as Settings > Multitasking & Gestures > Full Screen Apps. Otherwise iPad apps show a resize handle.
        xcrun simctl spawn "$id" defaults write com.apple.springboard SBMedusaMultitaskingEnabled -bool false
        xcrun simctl spawn "$id" defaults write com.apple.springboard SBChamoisWindowingEnabled -bool false
        # This service shows "Ready for Apple Intelligence" over the app, soon after the first start.
        xcrun simctl spawn "$id" launchctl disable user/foreground/com.apple.followupd
        xcrun simctl shutdown "$id"
    fi
    xcrun simctl bootstatus "$id" -b > /dev/null
    # The clock stays real, because the demo screens show when a block ends.
    xcrun simctl status_bar "$id" override --batteryState discharging --batteryLevel 100 --wifiBars 3 --cellularBars 4
    xcrun simctl install "$id" "$APP"

    log_step "Capturing $2 screens..."
    for screen in $SCREENS; do
        xcrun simctl launch --terminate-running-process "$id" raviriley.Willpower.mobile -demo -screen "$screen" > /dev/null
        sleep 4
        xcrun simctl io "$id" screenshot "$OUTPUT_DIR/captures/$device-$screen.png" 2> /dev/null
    done
    xcrun simctl shutdown "$id"
}

capture iphone iPhone com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max
capture ipad iPad com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB

log_step "Drawing the pages..."
xcrun swiftc -swift-version 6 -O "$PROJECT_DIR/scripts/appstore-screenshots.swift" -o "$OUTPUT_DIR/draw"
"$OUTPUT_DIR/draw" "$OUTPUT_DIR/captures" "$OUTPUT_DIR/screenshots"

log_info "Done. Look at the images in $OUTPUT_DIR/screenshots before you upload them."
