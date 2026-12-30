#!/bin/bash
#
# testflight.sh - Build the iPhone app and upload it to TestFlight
#
# Usage: ./scripts/testflight.sh <version>
#
# Xcode signs with the account from Xcode > Settings > Accounts and creates the
# certificate and profiles it needs. App Store Connect picks the next build number.
#

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_DIR/scripts/config.sh"

VERSION="${1:-}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Usage: $0 <X.Y.Z>" >&2
    exit 1
fi

OUTPUT_DIR="$BUILD_DIR/testflight"
ARCHIVE="$OUTPUT_DIR/WillpowerMobile.xcarchive"
OPTIONS="$OUTPUT_DIR/ExportOptions.plist"
rm -rf "$OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR"

log_step "Archiving Willpower for iPhone $VERSION..."
xcodebuild archive \
    -project "$PROJECT_DIR/Willpower.xcodeproj" \
    -scheme WillpowerMobile \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$OUTPUT_DIR/DerivedData" \
    -archivePath "$ARCHIVE" \
    -allowProvisioningUpdates \
    -quiet \
    MARKETING_VERSION="$VERSION"

cat > "$OPTIONS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key>
	<string>upload</string>
	<key>iCloudContainerEnvironment</key>
	<string>Production</string>
	<key>manageAppVersionAndBuildNumber</key>
	<true/>
	<key>method</key>
	<string>app-store-connect</string>
	<key>teamID</key>
	<string>NJ2SQLUU4U</string>
</dict>
</plist>
PLIST

log_step "Uploading to App Store Connect..."
xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportOptionsPlist "$OPTIONS" \
    -exportPath "$OUTPUT_DIR" \
    -allowProvisioningUpdates

log_info "Uploaded. The build shows up in TestFlight after Apple processes it."
