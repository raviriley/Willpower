#!/bin/bash
#
# appstore-changes.sh - Show what changed in the iPhone app since the last submitted version
#
# Usage: ./scripts/appstore-changes.sh
#
# Prints the number of the next version, the commits on GitHub's main that change files the iPhone app is
# built from, and the changes to CHANGELOG.md. It changes nothing.
#
# .agents/skills/release-ios/SKILL.md explains how to turn this into the App Store's release notes.
#

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_DIR/scripts/config.sh"

git -C "$PROJECT_DIR" fetch --tags origin main
read_versions
next=$(next_ios_version)
log_info "The next version is $next."
if jq -e --arg next "$next" 'any(.[]; .editable and .versionString == $next)' <<< "$versions" > /dev/null; then
    log_info "It is already open on App Store Connect, so it has to keep that number."
fi

last=$(jq 'map(select(.editable | not))[0] // empty' <<< "$versions")
if [ -z "$last" ]; then
    log_info "It is the first version, which has no release notes."
    exit 0
fi
version=$(jq -r .versionString <<< "$last")
state=$(jq -r .appVersionState <<< "$last")
if [ "$state" != READY_FOR_DISTRIBUTION ]; then
    log_warn "Version $version is $state. Apple allows one open version at a time, so the next one has to wait."
fi

build=$(connect versions view --version-id "$(jq -r .id <<< "$last")" --include-build --output json |
    jq -r '.included[] | select(.type == "builds") | .attributes.version')
tag="refs/tags/ios-$version-$build"
if ! git -C "$PROJECT_DIR" rev-parse --verify --quiet "$tag" > /dev/null; then
    fail "No tag ios-$version-$build shows which code version $version has. Tag the commit it was built from."
fi

log_step "Commits since build $build of $version, with the files of the iPhone app they change:"
ios_commits "$tag" origin/main --reverse --format='%n%h %s' --name-only
log_step "Changes to CHANGELOG.md since then:"
git -C "$PROJECT_DIR" --no-pager diff "$tag" origin/main -- CHANGELOG.md | tail -n +5
