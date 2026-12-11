#!/bin/bash
#
# github-release.sh - Create a GitHub Release with DMG and appcast
#
# Usage: ./scripts/github-release.sh <version>
#
# This script:
#   1. Runs the full release build (sign, notarize, DMG)
#   2. Generates appcast.xml for Sparkle updates
#   3. Creates a GitHub Release with all assets
#
# Prerequisites:
#   - gh CLI installed and authenticated: brew install gh && gh auth login
#   - Release scripts working (codesign.sh, notarize.sh, etc.)
#

set -euo pipefail

# Load shared configuration
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_DIR/scripts/config.sh"

VERSION="${1:-}"
if [ -z "$VERSION" ]; then
    echo "Usage: $0 <X.Y.Z> [--check]"
    echo ""
    echo "Creates a GitHub Release with signed, notarized DMG and appcast."
    echo ""
    echo "Example: $0 1.0.0"
    echo ""
    echo "Prerequisites:"
    echo "  - gh CLI: brew install gh && gh auth login"
    exit 1
fi

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Use a version in X.Y.Z format with digits only." >&2
    exit 1
fi
release_preflight "$VERSION"
if [ "$#" -eq 2 ] && [ "$2" = --check ]; then
    exit 0
fi
if [ "$#" -ne 1 ]; then
    echo "Usage: $0 <X.Y.Z> [--check]" >&2
    exit 1
fi

log_header "GitHub Release: v$VERSION"

# Preflight established that these files were clean before the build.
restore_version_files() {
    git -C "$PROJECT_DIR" restore -- Willpower.xcodeproj/project.pbxproj WillpowerDaemon/main.swift
}

# Step 1: Build release
log_step "Building release..."
trap 'restore_version_files; exit 130' INT TERM
if ! "$SCRIPTS_DIR/release.sh" "$VERSION"; then
    restore_version_files
    exit 1
fi
trap - INT TERM

# Commit only when release.sh actually updated the project.
if ! git -C "$PROJECT_DIR" diff --quiet -- Willpower.xcodeproj/project.pbxproj WillpowerDaemon/main.swift; then
    log_step "Committing version changes..."
    git -C "$PROJECT_DIR" add Willpower.xcodeproj/project.pbxproj WillpowerDaemon/main.swift
    git -C "$PROJECT_DIR" commit -m "Bump version to $VERSION"
    git -C "$PROJECT_DIR" push origin main
fi

# Paths
RELEASE_DIR="$RELEASES_DIR/$VERSION"
DMG_PATH="$RELEASE_DIR/Willpower-${VERSION}.dmg"
APPCAST_DIR="$BUILD_DIR/appcast"

if [ ! -f "$DMG_PATH" ]; then
    log_error "DMG not found: $DMG_PATH"
    exit 1
fi

# Step 2: Generate appcast
log_step "Generating appcast.xml..."

# Clean old appcast output to prevent stale data from being reused
rm -rf "$APPCAST_DIR"

# Set download URL prefix for GitHub Releases
export SPARKLE_DOWNLOAD_URL="https://github.com/$GITHUB_REPO/releases/download/v$VERSION/"

"$SCRIPTS_DIR/generate-appcast.sh" "$VERSION"

APPCAST_PATH="$APPCAST_DIR/appcast.xml"
if [ ! -s "$APPCAST_PATH" ]; then
    log_error "Sparkle did not generate an appcast."
    exit 1
fi
# Validate appcast references the correct version
if ! grep -q "shortVersionString>$VERSION<" "$APPCAST_PATH"; then
    log_error "Appcast validation failed: does not reference version $VERSION"
    log_error "Contents:"
    cat "$APPCAST_PATH"
    exit 1
fi
log_info "Appcast validated: contains version $VERSION"

# Step 3: Create GitHub Release
log_step "Creating GitHub Release v$VERSION..."

# Create release notes
RELEASE_NOTES=$(cat << EOF
## Willpower v$VERSION

### Installation
1. Download \`Willpower-$VERSION.dmg\`
2. Open the DMG
3. Drag Willpower to Applications
4. Launch and follow the setup wizard

### Requirements
- macOS 14.0 (Sonoma) or later
- A Mac with Apple silicon

### Checksums
\`\`\`
$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')  Willpower-$VERSION.dmg
\`\`\`
EOF
)

# Check again before publishing, in case another process created the release.
if gh release view "v$VERSION" --repo "$GITHUB_REPO" &>/dev/null; then
    log_error "GitHub release v$VERSION exists; resolve it before retrying."
    exit 1
fi

# Create release
gh release create "v$VERSION" \
    --repo "$GITHUB_REPO" \
    --title "Willpower v$VERSION" \
    --notes "$RELEASE_NOTES" \
    "$DMG_PATH" \
    "$APPCAST_PATH"

log_header "Release Complete!"

log_info "GitHub Release: https://github.com/$GITHUB_REPO/releases/tag/v$VERSION"
log_info ""
log_info "Downloads:"
log_info "  DMG: https://github.com/$GITHUB_REPO/releases/download/v$VERSION/Willpower-$VERSION.dmg"
log_info "  Appcast: https://github.com/$GITHUB_REPO/releases/download/v$VERSION/appcast.xml"
log_info ""
log_info "Users with existing installations will be notified of the update!"

log_step "Updating download URL in docs/index.html..."
DOCS_INDEX="$PROJECT_DIR/docs/index.html"
sed -i '' -E "s|releases/download/v[0-9]+\.[0-9]+\.[0-9]+/Willpower-[0-9]+\.[0-9]+\.[0-9]+\.dmg|releases/download/v$VERSION/Willpower-$VERSION.dmg|g" "$DOCS_INDEX"
sed -i '' -E "s|\"softwareVersion\": \"[0-9]+\.[0-9]+\.[0-9]+\"|\"softwareVersion\": \"$VERSION\"|g" "$DOCS_INDEX"
if ! git -C "$PROJECT_DIR" diff --quiet -- docs/index.html; then
    git -C "$PROJECT_DIR" add docs/index.html
    git -C "$PROJECT_DIR" commit -m "Update download link to v$VERSION"
    git -C "$PROJECT_DIR" push origin main
fi

git -C "$PROJECT_DIR" fetch --tags
log_info "Tag v$VERSION synced locally"
