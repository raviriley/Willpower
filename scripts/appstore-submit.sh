#!/bin/bash
#
# appstore-submit.sh - Submit a version of the iPhone app to App Review
#
# Usage: ./scripts/appstore-submit.sh <version> [--check]
#
# Run it on main, after scripts/testflight.sh has uploaded a build of the version. The build must have
# all the code of the iPhone app that is on main. It:
#   1. Creates the version on App Store Connect, if it is not there yet.
#   2. Makes the text in appstore/metadata and on App Store Connect the same, then commits and
#      pushes what that changed.
#   3. Attaches the newest build of the version.
#   4. Runs the readiness checks, and submits the version if they pass.
#
# It stops at the first problem. Fix it and run the script again to continue with the same version.
# A version that this script creates goes on sale as soon as Apple approves it.
#
# --check looks for problems it can find without changing anything, and submits nothing.
#

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_DIR/scripts/config.sh"

VERSION="${1:-}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || [ $# -gt 2 ] || [ "${2:---check}" != --check ]; then
    echo "Usage: $0 <X.Y.Z> [--check]" >&2
    exit 1
fi
NOTES=appstore/metadata/en-US/release_notes.txt

# Print a field of the version that is being submitted, or nothing if it does not exist yet.
this_version() {
    jq -r --arg version "$VERSION" --arg field "$1" '.[] | select(.versionString == $version) | .[$field]' <<< "$versions"
}

# Print a field of the newest other version.
last_version() {
    jq -r --arg version "$VERSION" --arg field "$1" 'map(select(.versionString != $version))[0][$field] // ""' <<< "$versions"
}

main_preflight

log_step "Reading App Store Connect..."
read_versions
state=$(this_version appVersionState)
if [ "$(this_version editable)" = false ]; then
    fail "Version $VERSION is $state, so it cannot be submitted."
elif [ -z "$state" ] && [ "$(last_version appVersionState)" != READY_FOR_DISTRIBUTION ]; then
    fail "Version $(last_version versionString) is $(last_version appVersionState). Apple allows one open version at a time."
fi

# An app's first version has no What's New.
if [ -n "$(last_version id)" ]; then
    if ! grep -q "[^[:space:]]" "$PROJECT_DIR/$NOTES" 2>/dev/null; then fail "Write what is new in $VERSION in $NOTES, and merge it."; fi
    last_notes=$(connect localizations list --version "$(last_version id)" --locale en-US --output json |
        jq -r '.data[0].attributes.whatsNew // ""')
    if [ "$(cat "$PROJECT_DIR/$NOTES")" = "$last_notes" ]; then
        fail "$NOTES still has the text of $(last_version versionString). Write what is new in $VERSION, and merge it."
    fi
fi

build=$(connect builds list --app "$APP_ID" --platform IOS --version "$VERSION" --processing-state all --exclude-expired \
    --sort -uploadedDate --output json | jq '.data[0] // empty | {id} + .attributes')
if [ -z "$build" ]; then fail "App Store Connect has no build of $VERSION. Run scripts/testflight.sh $VERSION, and wait until Apple has processed it."; fi
build_id=$(jq -r .id <<< "$build")
log_info "The newest build of $VERSION is $(jq -r '"\(.version), uploaded \(.uploadedDate) (\(.processingState))"' <<< "$build")."
if ! jq -e '.processingState == "VALID" or .processingState == "PROCESSING"' <<< "$build" > /dev/null; then
    fail "Apple could not process that build. Run scripts/testflight.sh $VERSION again."
fi
tag="ios-$VERSION-$(jq -r .version <<< "$build")"
git -C "$PROJECT_DIR" fetch --tags origin
if ! git -C "$PROJECT_DIR" merge-base --is-ancestor "refs/tags/$tag" HEAD 2> /dev/null; then
    fail "No tag $tag on main shows which code that build has. Run scripts/testflight.sh $VERSION on main."
fi
newer=$(ios_commits "refs/tags/$tag" HEAD)
if [ -n "$newer" ]; then
    fail "These commits on main changed files of the iPhone app after that build. Run scripts/testflight.sh $VERSION again.\n$newer"
fi

if [ $# -eq 2 ]; then
    log_info "Nothing stops the submission. scripts/appstore-sync.sh --check shows how the text differs."
    exit 0
fi

if [ -z "$state" ]; then
    log_step "Creating version $VERSION..."
    connect versions create --app "$APP_ID" --platform IOS --version "$VERSION" \
        --release-type AFTER_APPROVAL --copyright "$(last_version copyright)" > /dev/null
    for _ in 1 2 3 4 5 6; do
        read_versions
        if [ -n "$(this_version id)" ]; then break; fi
        sleep 5
    done
fi
version_id=$(this_version id)
if [ -z "$version_id" ]; then fail "App Store Connect does not show version $VERSION yet. Run this again in a minute."; fi

"$SCRIPTS_DIR/appstore-sync.sh" --for "$VERSION"
if [ -n "$(git -C "$PROJECT_DIR" status --porcelain appstore)" ]; then
    git -C "$PROJECT_DIR" add appstore
    git -C "$PROJECT_DIR" commit --quiet -m "Sync the App Store text for $VERSION"
    git -C "$PROJECT_DIR" push --quiet origin main ||
        fail "Could not push the commit with the synced text. Push main to GitHub, then run this again."
fi

log_step "Attaching the build..."
connect versions attach-build --version-id "$version_id" --build-id "$build_id" --wait > /dev/null

log_step "Running the readiness checks..."
# asc exits with an error when a check fails, but the report says which one.
report=$(connect validate --app "$APP_ID" --version-id "$version_id" --platform IOS --output json || true)
jq -r '.checks[] | select(.severity != "info") | "  \(.severity): \(.message). \(.remediation // "")"' <<< "$report"
if [ "$(jq -r .summary.blocking <<< "$report")" != 0 ]; then
    fail "Version $VERSION is not ready, so it was not submitted. Fix the errors above and run this again."
fi

log_step "Submitting..."
connect review submit --app "$APP_ID" --version-id "$version_id" --build-id "$build_id" --platform IOS --confirm > /dev/null
# App Store Connect can take a while to show the new state.
for _ in {1..24}; do
    read_versions
    state=$(this_version appVersionState)
    if [ "$state" = WAITING_FOR_REVIEW ] || [ "$state" = IN_REVIEW ]; then
        log_info "Submitted version $VERSION with build $(jq -r .version <<< "$build")."
        exit 0
    fi
    sleep 5
done
fail "asc submitted version $VERSION, but App Store Connect still shows it as $state after two minutes. Look at the submission there."
