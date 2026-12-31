#!/bin/bash
#
# testflight.sh - Build the iPhone app and upload it to TestFlight
#
# Usage: ./scripts/testflight.sh [version]
#
# Without a version, it uses the next one (see next_ios_version in config.sh).
#
# Xcode signs with the account from Xcode > Settings > Accounts and creates the
# certificate and profiles it needs. App Store Connect picks the next build number.
#
# On a clean main that matches GitHub, it tags the commit as ios-<version>-<build>.
# appstore-submit.sh submits only tagged builds. A build from anywhere else is for testing.
#

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_DIR/scripts/config.sh"

if [ $# -gt 1 ] || [[ ! "${1:-0.0.0}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Usage: $0 [X.Y.Z]" >&2
    exit 1
fi
git -C "$PROJECT_DIR" fetch --tags origin main
read_versions
VERSION="${1:-$(next_ios_version)}"
commit=""
if main_preflight; then
    commit=$(git -C "$PROJECT_DIR" rev-parse HEAD)
else
    log_warn "This build is only for testing, because it is not a build of main."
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

build=$(plutil -extract Distributions.0.uploadedBuildNumber raw -o - "$ARCHIVE/Info.plist")
if [ -n "$commit" ]; then
    git -C "$PROJECT_DIR" tag "ios-$VERSION-$build" "$commit"
    git -C "$PROJECT_DIR" push --quiet origin "ios-$VERSION-$build" ||
        fail "Uploaded build $build, but could not push its tag. Run git push origin ios-$VERSION-$build."
fi

log_step "Waiting for Apple to process build $build..."
connect builds wait --app "$APP_ID" --build-number "$build" --version "$VERSION" --platform IOS \
    --fail-on-invalid --timeout 60m > /dev/null
log_info "Build $build of $VERSION is on TestFlight."
