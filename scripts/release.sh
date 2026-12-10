#!/bin/bash
#
# release.sh - Complete release workflow for Willpower
#
# Usage: ./scripts/release.sh <version>
#
# This script automates the entire release process:
#   0. Update version numbers in Xcode project
#   1. Clean build in Release configuration
#   2. Code sign with Developer ID
#   3. Notarize with Apple
#   4. Create signed and notarized DMG
#
# Prerequisites:
#   - Xcode Command Line Tools
#   - Developer ID Application certificate installed
#   - Notary credentials stored under NOTARY_PROFILE in config.sh
#   - brew install create-dmg
#

set -euo pipefail

# Load shared configuration
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_DIR/scripts/config.sh"

# Script-specific config
SCHEME="Willpower"
CONFIGURATION="Release"

# Validate arguments
VERSION="${1:-}"
if [ -z "$VERSION" ]; then
    echo "Usage: $0 <version>"
    echo ""
    echo "Complete release workflow for Willpower."
    echo ""
    echo "Arguments:"
    echo "  version    Version string (e.g., 1.0.0, 1.2.3)"
    echo ""
    echo "Example:"
    echo "  $0 1.0.0"
    echo ""
    echo "Prerequisites:"
    echo "  - Xcode Command Line Tools installed"
    echo "  - Developer ID Application certificate in Keychain"
    echo "  - Notary credentials stored:"
    echo "      xcrun notarytool store-credentials \"$NOTARY_PROFILE\""
    echo "  - create-dmg installed: brew install create-dmg"
    exit 1
fi

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Use a version in X.Y.Z format with digits only." >&2
    exit 1
fi

# Validate prerequisites
log_header "Checking Prerequisites"

# Check Xcode
if ! xcodebuild -version &>/dev/null; then
    log_error "Xcode Command Line Tools not found"
    exit 1
fi
XCODE_VERSION=$(xcodebuild -version)
XCODE_VERSION=${XCODE_VERSION%%$'\n'*}
log_info "Xcode: $XCODE_VERSION"

# Check signing identity (from config.sh)
if ! security find-identity -v -p codesigning | grep -q "$SIGNING_IDENTITY"; then
    log_error "Signing identity not found: $SIGNING_IDENTITY"
    exit 1
fi
log_info "Signing identity: Found"

# Check notary credentials
if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" &>/dev/null; then
    log_error "Notary profile $NOTARY_PROFILE is unavailable; configure it before releasing."
    exit 1
fi
log_info "Notary profile: $NOTARY_PROFILE"

# Check create-dmg
if ! command -v create-dmg &>/dev/null; then
    log_error "create-dmg not found. Install with: brew install create-dmg"
    exit 1
fi
log_info "create-dmg: Installed"

# Create directories
mkdir -p "$BUILD_DIR"
mkdir -p "$RELEASES_DIR/$VERSION"

RELEASE_OUTPUT_DIR="$RELEASES_DIR/$VERSION"

# Update version numbers in Xcode project
log_header "Updating Version Numbers"

PBXPROJ="$PROJECT_DIR/Willpower.xcodeproj/project.pbxproj"

# Only advance the build number when changing the marketing version.
CURRENT_BUILD=$(grep -m1 'CURRENT_PROJECT_VERSION = ' "$PBXPROJ" | sed 's/.*= \([0-9]*\);/\1/')
CURRENT_VERSION=$(grep -m1 'MARKETING_VERSION = ' "$PBXPROJ" | sed 's/.*= \([^;]*\);/\1/')
NEW_BUILD="$CURRENT_BUILD"
if [ "$CURRENT_VERSION" != "$VERSION" ]; then
    NEW_BUILD=$((CURRENT_BUILD + 1))
fi

# Update MARKETING_VERSION (appears twice - Debug and Release configs)
sed -i '' "s/MARKETING_VERSION = [^;]*;/MARKETING_VERSION = $VERSION;/g" "$PBXPROJ"

# Update CURRENT_PROJECT_VERSION (appears twice - Debug and Release configs)
sed -i '' "s/CURRENT_PROJECT_VERSION = [^;]*;/CURRENT_PROJECT_VERSION = $NEW_BUILD;/g" "$PBXPROJ"

log_info "MARKETING_VERSION = $VERSION"
log_info "CURRENT_PROJECT_VERSION = $NEW_BUILD (was $CURRENT_BUILD)"

# Update daemon version string in main.swift
DAEMON_MAIN="$PROJECT_DIR/WillpowerDaemon/main.swift"
sed -i '' "s/private let daemonVersion = \"[^\"]*\"/private let daemonVersion = \"$VERSION\"/" "$DAEMON_MAIN"
log_info "Daemon version = $VERSION"

DMG_PATH="$RELEASE_OUTPUT_DIR/Willpower-${VERSION}.dmg"
if [ -f "$DMG_PATH" ] &&
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$RELEASE_OUTPUT_DIR/Willpower.app/Contents/Info.plist" 2>/dev/null || true)" = "$VERSION" ] &&
    xcrun stapler validate "$DMG_PATH" >/dev/null 2>&1; then
    log_info "Validated existing DMG for $VERSION; skipping build and notarization."
    exit 0
fi

log_header "Step 1/4: Building Release"

log_step "Cleaning previous builds..."
rm -rf "$BUILD_DIR/Build"
rm -rf "$BUILD_DIR/DerivedData"

log_step "Building $SCHEME in $CONFIGURATION configuration..."
xcodebuild -project "$PROJECT_DIR/Willpower.xcodeproj" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -derivedDataPath "$BUILD_DIR/DerivedData" \
    clean build \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    2>&1 | tee "$BUILD_DIR/xcodebuild.log" || {
        statuses=("${PIPESTATUS[@]}")
        status=${statuses[0]}
        if [ "$status" -eq 0 ]; then status=1; fi
        log_error "xcodebuild failed (status $status); see $BUILD_DIR/xcodebuild.log"
        exit "$status"
    }

# Find the built app
APP_PATH=$(find "$BUILD_DIR/DerivedData/Build/Products/Release" -maxdepth 1 -name "Willpower.app" -type d -print -quit)
if [ -z "$APP_PATH" ] || [ ! -d "$APP_PATH" ]; then
    log_error "Build failed - Willpower.app not found"
    log_error "Check Xcode for build errors"
    exit 1
fi

log_info "Build complete: $APP_PATH"

# Copy to release directory for processing
RELEASE_APP_PATH="$RELEASE_OUTPUT_DIR/Willpower.app"
rm -rf "$RELEASE_APP_PATH"
cp -R "$APP_PATH" "$RELEASE_APP_PATH"

log_header "Step 2/4: Code Signing"

"$SCRIPTS_DIR/codesign.sh" "$RELEASE_APP_PATH"

log_header "Step 3/4: Notarization"

"$SCRIPTS_DIR/notarize.sh" "$RELEASE_APP_PATH"

log_header "Step 4/4: Creating DMG"

"$SCRIPTS_DIR/create-dmg.sh" "$RELEASE_APP_PATH" "$VERSION"

# Move the validated DMG to the release directory.
if [ ! -f "$BUILD_DIR/Willpower-${VERSION}.dmg" ]; then
    log_error "Validated DMG not found in $BUILD_DIR."
    exit 1
fi
mv "$BUILD_DIR/Willpower-${VERSION}.dmg" "$RELEASE_OUTPUT_DIR/"

DMG_PATH="$RELEASE_OUTPUT_DIR/Willpower-${VERSION}.dmg"

log_header "Release Complete!"

log_info "Version: $VERSION"
log_info "Output directory: $RELEASE_OUTPUT_DIR"
log_info ""
log_info "Release artifacts:"
if [ -d "$RELEASE_APP_PATH" ]; then
    APP_SIZE=$(du -sh "$RELEASE_APP_PATH" | cut -f1)
    log_info "  - Willpower.app ($APP_SIZE)"
fi
if [ -f "$DMG_PATH" ]; then
    DMG_SIZE=$(du -h "$DMG_PATH" | cut -f1)
    log_info "  - Willpower-${VERSION}.dmg ($DMG_SIZE)"
fi
