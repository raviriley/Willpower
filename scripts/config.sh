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
# The iPhone app on App Store Connect
APP_ID=6852046860
# The states in which Apple accepts changes to a version of the iPhone app
EDITABLE_STATES="PREPARE_FOR_SUBMISSION READY_FOR_REVIEW DEVELOPER_REJECTED REJECTED METADATA_REJECTED INVALID_BINARY"

# === Derived paths ===
# These are computed relative to the script that sources this file

if [ -z "${PROJECT_DIR:-}" ]; then
    PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
SCRIPTS_DIR="$PROJECT_DIR/scripts"
BUILD_DIR="$PROJECT_DIR/build"
RELEASES_DIR="$PROJECT_DIR/releases"
ICLOUD_PROFILE="$PROJECT_DIR/signing/Willpower.provisionprofile"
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

fail() {
    log_error "$1" >&2
    exit 1
}

log_header() {
    echo ""
    echo -e "${MAGENTA}════════════════════════════════════════════════════════════${NC}"
    echo -e "${MAGENTA}  $1${NC}"
    echo -e "${MAGENTA}════════════════════════════════════════════════════════════${NC}"
    echo ""
}

# macOS stops an app that claims iCloud without a Developer ID profile that allows it.
# Print why the profile cannot be used, or nothing when it can.
icloud_profile_problem() {
    local plist expires allowed
    if [ ! -f "$ICLOUD_PROFILE" ]; then
        echo "signing/Willpower.provisionprofile is missing"
        return
    fi
    if ! plist=$(security cms -D -i "$ICLOUD_PROFILE" 2>/dev/null); then
        echo "signing/Willpower.provisionprofile is not a provisioning profile"
        return
    fi
    expires=$(plutil -extract ExpirationDate raw -o - - <<<"$plist")
    allowed=$(plutil -extract Entitlements xml1 -o - - <<<"$plist")
    if [[ "$expires" < "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ]]; then
        echo "the profile expired on $expires"
    elif [ "$(plutil -extract ProvisionsAllDevices raw -o - - <<<"$plist" 2>/dev/null)" != true ]; then
        echo "the profile is not a Developer ID profile"
    elif ! grep -q "<string>NJ2SQLUU4U.raviriley.Willpower</string>" <<<"$allowed"; then
        echo "the profile is for another app"
    elif ! grep -q "<string>iCloud.raviriley.Willpower</string>" <<<"$allowed"; then
        echo "the profile does not allow the iCloud.raviriley.Willpower container"
    elif ! grep -q "<key>com.apple.developer.aps-environment</key>" <<<"$allowed"; then
        echo "the profile does not allow push notifications"
    fi
}

# Print the bullets under "### <version>" in CHANGELOG.md, with the "#### "
# headings that group them. They become the release notes in Sparkle's update
# window and on the GitHub release.
changelog_notes() {
    awk -v heading="### $1" '
        $0 == heading { found = 1; next }
        found && /^##?#? / { exit }
        found && /^#### / { if (printed) print ""; print; printed = 1 }
        found && /^- / { print; printed = 1 }
    ' "$PROJECT_DIR/CHANGELOG.md"
}

# Turn the output of changelog_notes into HTML for Sparkle's update window.
changelog_html() {
    sed -E -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' \
        -e 's|\[([^]]+)\]\((https://[^)]+)\)|<a href="\2">\1</a>|g' |
        awk '
            /^#### / { if (list) print "</ul>"; list = 0; print "<h3>" substr($0, 6) "</h3>" }
            /^- / { if (!list) print "<ul>"; list = 1; print "<li>" substr($0, 3) "</li>" }
            END { if (list) print "</ul>" }
        '
}

# Run asc with the profile of this app's team. The default profile can be another team.
connect() {
    asc --profile "${ASC_PROFILE:-willpower}" "$@"
}

# Save every version of the iPhone app in $versions, newest first.
read_versions() {
    versions=$(connect versions list --app "$APP_ID" --platform IOS --output json |
        jq -e --arg editable "$EDITABLE_STATES" '[.data[] | {id} + .attributes |
            .editable = (.appVersionState | IN($editable | splits(" ")))] | sort_by(.createdDate) | reverse')
}

# Print the number of the next version of the iPhone app. Run read_versions and fetch origin first.
# A version that is open on App Store Connect comes first. Otherwise it is the highest of the version
# after the last one, the version of the Mac app, and the versions that testflight.sh uploaded from main.
next_ios_version() {
    local open
    open=$(jq -r 'map(select(.editable))[0].versionString // ""' <<< "$versions")
    if [ -n "$open" ]; then
        echo "$open"
        return
    fi
    {
        jq -r '.[0].versionString // "1.0.-1" | split(".") | "\(.[0]).\(.[1]).\((.[2] // 0 | tonumber) + 1)"' <<< "$versions"
        git -C "$PROJECT_DIR" show origin/main:Willpower.xcodeproj/project.pbxproj |
            sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p'
        git -C "$PROJECT_DIR" tag --list 'ios-*' | sed -E 's/^ios-(.*)-[0-9]+$/\1/'
    } | sort -V | tail -1
}

# List the commits after $1, up to $2, that change files the iPhone app is built from. The Xcode project
# lists the files it shares with the Mac app. More arguments go to git log.
ios_commits() {
    local from="$1" to="$2" shared
    shift 2
    shared=$(git -C "$PROJECT_DIR" show "$to:Willpower.xcodeproj/project.pbxproj" | plutil -convert json -o - - | jq -r '.objects as $all | $all[] |
        select(.isa == "PBXFileSystemSynchronizedRootGroup" and .path == "Willpower") | $all[.exceptions[]] |
        select($all[.target].name == "WillpowerMobile") | "Willpower/" + .membershipExceptions[]') || return 1
    # $shared is one path on each line, without spaces.
    git -C "$PROJECT_DIR" --no-pager log --format='%h %s' "$@" "$from..$to" -- WillpowerMobile WillpowerMobileShared \
        WillpowerMonitor WillpowerShield WillpowerKit/Package.swift WillpowerKit/Sources Willpower.xcodeproj $shared
}

# Check that this is a clean main that matches GitHub. Fetch updates refs but never changes the worktree.
main_preflight() {
    if [ -n "$(git -C "$PROJECT_DIR" status --porcelain)" ]; then
        echo "Working tree is dirty; commit or discard changes before releasing." >&2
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
}

# Read-only preflight for a Mac release.
release_preflight() {
    local version="$1" tag="v$1"
    main_preflight || return 1
    if ! grep -q "^- " <<<"$(changelog_notes "$version")"; then
        echo "CHANGELOG.md has no notes under '### $version'; rename the Unreleased section before releasing." >&2
        return 1
    fi
    local problem
    problem=$(icloud_profile_problem)
    if [ -n "$problem" ] && [ -z "${WILLPOWER_WITHOUT_ICLOUD:-}" ]; then
        echo "iCloud sync would be off in this release: $problem. See DEVELOPMENT.md, or set WILLPOWER_WITHOUT_ICLOUD=1 to release without sync." >&2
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
