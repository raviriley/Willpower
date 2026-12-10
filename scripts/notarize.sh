#!/bin/bash
#
# notarize.sh - Submit the Willpower app to Apple's notarization service
#
# Usage: ./scripts/notarize.sh /path/to/Willpower.app
#
# Prerequisites:
#   - App must be code signed with Developer ID Application certificate
#   - Credentials stored under NOTARY_PROFILE in config.sh
#
# The script will:
#   1. Create a ZIP of the app for upload
#   2. Submit to Apple's notary service
#   3. Wait for completion
#   4. Staple the notarization ticket to the app
#

set -euo pipefail

# Load shared configuration
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_DIR/scripts/config.sh"

# Validate arguments
APP_PATH="${1:-}"
if [ -z "$APP_PATH" ]; then
    echo "Usage: $0 /path/to/Willpower.app"
    echo ""
    echo "Submits the signed app to Apple's notarization service."
    echo ""
    echo "Prerequisites:"
    echo "  1. App must be code signed (run ./scripts/codesign.sh first)"
    echo "  2. Notary credentials stored in Keychain:"
    echo "     xcrun notarytool store-credentials \"$NOTARY_PROFILE\" \\"
    echo "         --key ~/path/to/AuthKey.p8 \\"
    echo "         --key-id YOUR_KEY_ID \\"
    echo "         --issuer YOUR_ISSUER_ID"
    exit 1
fi

if [ ! -d "$APP_PATH" ]; then
    log_error "App not found: $APP_PATH"
    exit 1
fi

# Verify credentials are stored
log_info "Verifying notary credentials..."
if ! xcrun notarytool store-credentials --help >/dev/null 2>&1; then
    log_error "notarytool not available. Ensure Xcode Command Line Tools are installed."
    exit 1
fi

# Verify app is signed
log_info "Verifying app is code signed..."
if ! codesign --verify --deep --strict "$APP_PATH" 2>/dev/null; then
    log_error "App is not properly signed. Run ./scripts/codesign.sh first."
    exit 1
fi

log_info "=== Notarizing Willpower.app ==="

# Step 1: Create ZIP for upload
ZIP_PATH="${APP_PATH%.app}-notarization.zip"
log_step "Creating ZIP archive for upload..."
log_info "  Output: $ZIP_PATH"

# Remove old zip if exists
rm -f "$ZIP_PATH"

# Create zip preserving resource forks and metadata
ditto -c -k --keepParent "$APP_PATH" "$ZIP_PATH"

ZIP_SIZE=$(du -h "$ZIP_PATH" | cut -f1)
log_info "  Size: $ZIP_SIZE"

# Submit, require Accepted, staple and validate.
notarize_and_staple "$ZIP_PATH" "$APP_PATH"
log_step "Final Gatekeeper assessment..."
if spctl --assess --verbose=4 --type execute "$APP_PATH" 2>&1; then
    log_info "Gatekeeper assessment: PASSED"
else
    log_error "Gatekeeper assessment failed after notarization."
    exit 1
fi

# Cleanup
rm -f "$ZIP_PATH"

log_info "=== Notarization complete ==="
log_info "The app is now ready for distribution."
log_info "Next step: Run ./scripts/create-dmg.sh $APP_PATH"
