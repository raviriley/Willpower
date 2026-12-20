#!/bin/bash
#
# generate-appcast.sh - Generate Sparkle appcast.xml for updates
#
# Usage: ./scripts/generate-appcast.sh <X.Y.Z>
#
# This script:
#   1. Stages the DMG for the requested release
#   2. Signs it with your EdDSA private key (from Keychain)
#   3. Generates appcast.xml with update information
#   4. Publishes only the current DMG, without stale delta references
#
# Prerequisites:
#   - Sparkle added to project (for generate_appcast tool)
#   - EdDSA key in Keychain (run generate-sparkle-keys.sh first)
#   - At least one release DMG in releases/ folder
#

set -euo pipefail

# Load shared configuration
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_DIR/scripts/config.sh"

# Script-specific paths
OUTPUT_DIR="$BUILD_DIR/appcast"
VERSION="${1:-}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Usage: $0 <X.Y.Z>" >&2
    exit 1
fi
DMG_PATH="$RELEASES_DIR/$VERSION/Willpower-$VERSION.dmg"

echo ""
echo -e "${BLUE}════════════════════════════════════════════════════════════${NC}"
echo -e "${BLUE}  Sparkle Appcast Generator${NC}"
echo -e "${BLUE}════════════════════════════════════════════════════════════${NC}"
echo ""

# Check for releases
if [ ! -f "$DMG_PATH" ]; then
    log_error "Release DMG not found: $DMG_PATH"
    log_error "Run ./scripts/release.sh first to create a release"
    exit 1
fi

# Use only the Sparkle tools from this release build.
GENERATE_APPCAST="$SPARKLE_BIN/generate_appcast"
if [ ! -x "$GENERATE_APPCAST" ]; then
    log_error "Sparkle's generate_appcast not found at $GENERATE_APPCAST; build this release first."
    exit 1
fi

log_info "Using generate_appcast: $GENERATE_APPCAST"

# Check for EdDSA signing key in Keychain
if ! security find-generic-password -s "https://sparkle-project.org" -a "ed25519" &>/dev/null; then
    log_error "No EdDSA signing key found in Keychain"
    echo ""
    echo "Run ./scripts/generate-sparkle-keys.sh first to create a signing key."
    echo ""
    exit 1
fi

log_info "Found EdDSA signing key in Keychain"

# Prepare output directory
mkdir -p "$OUTPUT_DIR"
rm -f "$OUTPUT_DIR/appcast.xml"

# Only the current DMG is uploaded, so do not stage older releases.
STAGING_DIR="$OUTPUT_DIR/staging"
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR"
cp "$DMG_PATH" "$STAGING_DIR/"

# generate_appcast embeds an HTML file named after the archive as the
# item's release notes, which Sparkle shows in its update window.
NOTES=$(changelog_notes "$VERSION")
if [ -z "$NOTES" ]; then
    log_error "CHANGELOG.md has no notes under '### $VERSION'."
    exit 1
fi
{
    echo "<h2>What's New in $VERSION</h2>"
    echo "<ul>"
    printf '%s\n' "$NOTES" | sed -e 's/^- //' -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' \
        -e 's|^|<li>|' -e 's|$|</li>|'
    echo "</ul>"
} > "$STAGING_DIR/Willpower-$VERSION.html"

# Generate appcast
log_step "Generating appcast.xml..."

GENERATE_ARGS=()

# Sparkle's generate_appcast automatically uses key from Keychain
log_info "Signing with EdDSA key from Keychain"

# Add download URL prefix if configured
DOWNLOAD_URL_PREFIX="${SPARKLE_DOWNLOAD_URL:-}"
if [ -n "$DOWNLOAD_URL_PREFIX" ]; then
    log_info "Using download URL prefix: $DOWNLOAD_URL_PREFIX"
    GENERATE_ARGS+=(--download-url-prefix "$DOWNLOAD_URL_PREFIX")
fi

# Run generate_appcast
"$GENERATE_APPCAST" ${GENERATE_ARGS[@]+"${GENERATE_ARGS[@]}"} "$STAGING_DIR" || {
    log_error "generate_appcast failed"
    log_error "This may happen if:"
    log_error "  - DMG files are not properly signed"
    log_error "  - App bundle is missing CFBundleVersion"
    echo ""
    log_info "Try running manually:"
    log_info "  $GENERATE_APPCAST $STAGING_DIR"
    exit 1
}

# Move generated files to output
if [ ! -s "$STAGING_DIR/appcast.xml" ]; then
    log_error "generate_appcast did not produce appcast.xml."
    exit 1
fi
if ! grep -q "What's New in $VERSION" "$STAGING_DIR/appcast.xml"; then
    log_error "generate_appcast did not embed the release notes."
    exit 1
fi
# generate_appcast only warns when the Keychain key does not match the app's
# SUPublicEDKey, and then writes the update without a signature, which every
# installed copy would reject.
if ! grep -q 'sparkle:edSignature=' "$STAGING_DIR/appcast.xml"; then
    log_error "The update in appcast.xml is not signed. Check that the Keychain key matches SUPublicEDKey."
    exit 1
fi
mv "$STAGING_DIR/appcast.xml" "$OUTPUT_DIR/"
log_info "Generated: $OUTPUT_DIR/appcast.xml"

# Clean up staging
rm -rf "$STAGING_DIR"

echo ""
echo -e "${GREEN}════════════════════════════════════════════════════════════${NC}"
echo -e "${GREEN}  Appcast Generation Complete${NC}"
echo -e "${GREEN}════════════════════════════════════════════════════════════${NC}"
echo ""
echo "Generated files:"
ls -la "$OUTPUT_DIR/"
echo ""

# Show appcast contents
if [ -f "$OUTPUT_DIR/appcast.xml" ]; then
    echo "Appcast preview:"
    echo "────────────────────────────────────────"
    head -50 "$OUTPUT_DIR/appcast.xml"
    echo ""
    echo "────────────────────────────────────────"
fi
