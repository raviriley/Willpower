#!/bin/bash
set -euo pipefail
#
# config.sh - Shared configuration for Willpower release scripts
#
# This file is sourced by other scripts. Do not run directly.
#

# === Release Configuration ===
# Update these values for your project

SIGNING_IDENTITY="Developer ID Application: Ravi Riley (NJ2SQLUU4U)"
NOTARY_PROFILE="willpower-notary"
GITHUB_REPO="raviriley/Willpower"

# === Derived paths ===
# These are computed relative to the script that sources this file

if [ -z "${PROJECT_DIR:-}" ]; then
    PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
SCRIPTS_DIR="$PROJECT_DIR/scripts"
BUILD_DIR="$PROJECT_DIR/build"
RELEASES_DIR="$PROJECT_DIR/releases"
SPARKLE_BIN="$BUILD_DIR/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin"

# === Colors for output ===
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
NC='\033[0m' # No Color

# === Logging functions ===
log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

log_step() {
    echo -e "${BLUE}[STEP]${NC} $1"
}

log_header() {
    echo ""
    echo -e "${MAGENTA}════════════════════════════════════════════════════════════${NC}"
    echo -e "${MAGENTA}  $1${NC}"
    echo -e "${MAGENTA}════════════════════════════════════════════════════════════${NC}"
    echo ""
}

# Print the bullet lines under "### <version>" in CHANGELOG.md. They become
# the release notes in Sparkle's update window and on the GitHub release.
changelog_notes() {
    awk -v heading="### $1" '
        $0 == heading { found = 1; next }
        found && /^#/ { exit }
        found && /^- / { print }
    ' "$PROJECT_DIR/CHANGELOG.md"
}

# Read-only release preflight. Fetch updates refs but never changes the worktree.
release_preflight() {
    local version="$1" tag="v$1"
    if [ -n "$(git -C "$PROJECT_DIR" status --porcelain)" ]; then
        echo "Working tree is dirty; commit or discard changes before releasing." >&2
        return 1
    fi
    if [ -z "$(changelog_notes "$version")" ]; then
        echo "CHANGELOG.md has no notes under '### $version'; rename the Unreleased section before releasing." >&2
        return 1
    fi
    if [ "$(git -C "$PROJECT_DIR" branch --show-current)" != main ]; then
        echo "Switch to the main branch before releasing." >&2
        return 1
    fi
    if ! git -C "$PROJECT_DIR" fetch origin main --quiet; then
        echo "Fetch origin/main and fix the connection before releasing." >&2
        return 1
    fi
    if [ "$(git -C "$PROJECT_DIR" rev-parse HEAD)" != "$(git -C "$PROJECT_DIR" rev-parse refs/remotes/origin/main)" ]; then
        echo "Sync main with origin/main before releasing." >&2
        return 1
    fi
    if git -C "$PROJECT_DIR" show-ref --verify --quiet "refs/tags/$tag"; then
        echo "Tag $tag exists locally; resolve the existing release before retrying." >&2
        return 1
    fi
    local remote_tags
    if ! remote_tags=$(git -C "$PROJECT_DIR" ls-remote --tags origin "refs/tags/$tag"); then
        echo "Check origin tags and fix the connection before releasing." >&2
        return 1
    fi
    if [ -n "$remote_tags" ]; then
        echo "Tag $tag exists on origin; resolve the existing release before retrying." >&2
        return 1
    fi
    if ! command -v gh >/dev/null 2>&1 || ! gh auth status >/dev/null 2>&1; then
        echo "Authenticate gh with gh auth login before releasing." >&2
        return 1
    fi
    if gh release view "$tag" --repo "$GITHUB_REPO" >/dev/null 2>&1; then
        echo "GitHub release $tag exists; resolve it before retrying." >&2
        return 1
    fi
    echo "Release preflight passed for $version."
}

# Sparkle compares build numbers, so a release must carry a build number
# higher than the last tagged release. Reruns keep the number they set.
next_build_number() {
    local pbxproj="$PROJECT_DIR/Willpower.xcodeproj/project.pbxproj" current last_tag last=0
    current=$(grep -m1 'CURRENT_PROJECT_VERSION = ' "$pbxproj" | sed 's/.*= \([0-9]*\);/\1/')
    git -C "$PROJECT_DIR" fetch --quiet --tags origin 2>/dev/null || log_warn "Could not fetch tags; using local tags." >&2
    last_tag=$(git -C "$PROJECT_DIR" tag --list 'v[0-9]*' --sort=-v:refname | head -1)
    if [ -n "$last_tag" ]; then
        last=$(git -C "$PROJECT_DIR" show "$last_tag:Willpower.xcodeproj/project.pbxproj" |
            grep -m1 'CURRENT_PROJECT_VERSION = ' | sed 's/.*= \([0-9]*\);/\1/')
    fi
    if [ "$current" -gt "$last" ]; then
        echo "$current"
    else
        echo $((last + 1))
    fi
}

notarize_and_staple() {
    local artifact="$1" staple_target="${2:-$1}" output status
    output=$(xcrun notarytool submit "$artifact" --keychain-profile "$NOTARY_PROFILE" \
        --wait --output-format json) || {
        printf '%s\n' "$output" >&2
        log_error "Notary submission failed for $artifact."
        return 1
    }
    echo "$output"
    status=$(printf '%s' "$output" | /usr/bin/plutil -extract status raw -o - -) || {
        log_error "Cannot read notarization status for $artifact."
        return 1
    }
    if [ "$status" != Accepted ]; then
        log_error "Notarization status is $status for $artifact; inspect the notary log."
        return 1
    fi
    xcrun stapler staple "$staple_target"
    xcrun stapler validate "$staple_target"
}
