#!/bin/bash
#
# appstore-sync.sh - Keep the App Store text in appstore/metadata and on App Store Connect the same
#
# Usage: ./scripts/appstore-sync.sh [--check | --for <version>]
#
# scripts/appstore-submit.sh runs it for each new version. Run it yourself, on main, only to send new
# promotional text between versions. It reads App Store Connect first:
#   - Text that changed only on the website is copied into the file.
#   - Text that changed only in the file is sent to App Store Connect.
#   - Text that changed in both places is merged, as git merges branches. If both changed the same
#     lines, the file gets conflict markers and nothing is sent. Fix them and run this again.
# --check shows the differences, changes nothing, and exits with 1 if this script would fix any.
# --for exits with 1 unless this is the newest version on App Store Connect and has every text at the end.
#
# Apple locks most of the text while a version is in review or on sale. An edit then waits in its
# file until the app has a version that can be edited, and --check does not exit with 1 for it.
#
# Needs asc (brew install asc) with a profile named "willpower". See DEVELOPMENT.md.
#

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
source "$PROJECT_DIR/scripts/config.sh"

LOCALE=en-US
METADATA="$PROJECT_DIR/appstore/metadata"
# The version and the git hash of each text that App Store Connect had after the last run. They show
# which side changed.
LAST_SYNCED="$PROJECT_DIR/appstore/last-synced.txt"

# The part of App Store Connect, the file, the field, the asc flag, and Apple's limit in characters.
# The review contact's name, phone, and email are not here, because this repository is public.
FIELDS="\
app-info $LOCALE/name.txt name --name 30
app-info $LOCALE/subtitle.txt subtitle --subtitle 30
app-info $LOCALE/privacy_url.txt privacyPolicyUrl --privacy-policy-url 255
version $LOCALE/description.txt description --description 4000
version $LOCALE/keywords.txt keywords --keywords 100
version $LOCALE/promotional_text.txt promotionalText --promotional-text 170
version $LOCALE/support_url.txt supportUrl --support-url 255
version $LOCALE/marketing_url.txt marketingUrl --marketing-url 255
version $LOCALE/release_notes.txt whatsNew --whats-new 4000
review review_information/notes.txt notes --notes 4000"

CHECK="" FOR=""
if [ $# -eq 1 ] && [ "$1" = --check ]; then
    CHECK=1
elif [ $# -eq 2 ] && [ "$1" = --for ]; then
    FOR="$2"
elif [ $# -gt 0 ]; then
    echo "Usage: $0 [--check | --for <version>]" >&2
    exit 1
fi
if [ -z "$CHECK" ] && [ "$(git -C "$PROJECT_DIR" branch --show-current)" != main ]; then
    fail "Merge your changes and run this on main, so that the App Store never gets text from a branch. --check works on any branch."
fi

WORK=$(mktemp -d)
THEIRS="$WORK/app-store-connect"
trap 'rm -rf "$WORK"' EXIT

# Save the text on App Store Connect in $THEIRS, in the same layout as $METADATA. A missing text is an empty file.
fetch() {
    local part file field rest
    read -r VERSION_ID VERSION_STATE VERSION < <(connect versions list --app "$APP_ID" --platform IOS --output json |
        jq -r '.data | max_by(.attributes.createdDate) | "\(.id) \(.attributes.appVersionState) \(.attributes.versionString)"')
    # While a new version of a released app is prepared, the app has two of these.
    read -r INFO_ID INFO_STATE < <(connect apps info list --app "$APP_ID" --output json |
        jq -r --arg states "$EDITABLE_STATES" '.data | max_by(.attributes.state as $state | $states | contains($state)) | "\(.id) \(.attributes.state)"')

    connect localizations list --app "$APP_ID" --app-info "$INFO_ID" --type app-info --locale "$LOCALE" --output json |
        jq -e '.data[0].attributes' > "$WORK/app-info.json" || fail "Could not read the app information."
    connect localizations list --version "$VERSION_ID" --locale "$LOCALE" --output json |
        jq -e '.data[0].attributes' > "$WORK/version.json" || fail "Could not read the text of the newest version."
    connect review details-for-version --version-id "$VERSION_ID" --output json |
        jq -e '.data | {id, notes: .attributes.notes}' > "$WORK/review.json" || fail "Could not read the review notes."

    while read -r part file field rest; do
        mkdir -p "$THEIRS/$(dirname "$file")"
        jq -r --arg field "$field" '.[$field] // "" | gsub("\r"; "") | sub("\\s+$"; "") | select(. != "")' \
            "$WORK/$part.json" > "$THEIRS/$file"
    done <<< "$FIELDS"
}

is_editable() {
    case "$1 $2" in
        *promotional_text.txt) return 0 ;; # Apple accepts a new one at any time.
        app-info*) [[ " $EDITABLE_STATES " == *" $INFO_STATE "* ]] ;;
        *) [[ " $EDITABLE_STATES " == *" $VERSION_STATE "* ]] ;;
    esac
}

# -w keeps the text in git, so that the next merge can start from it.
save_last_synced() {
    local part file rest
    echo "$VERSION_ID version" > "$LAST_SYNCED"
    while read -r part file rest; do
        echo "$(git -C "$PROJECT_DIR" hash-object -w --no-filters "$THEIRS/$file") $file"
    done <<< "$FIELDS" >> "$LAST_SYNCED"
}

if unresolved=$(grep -rlE '^(<<<<<<<|>>>>>>>) ' "$METADATA" 2>/dev/null); then
    fail "Fix the conflict markers first: $unresolved"
fi

log_step "Reading App Store Connect..."
fetch
if [ -n "$FOR" ] && [ "$VERSION" != "$FOR" ]; then fail "The newest version on App Store Connect is $VERSION, not $FOR."; fi
touch "$WORK/send"
differs="" waiting="" conflicts="" new_version=""
if ! grep -qxF "$VERSION_ID version" "$LAST_SYNCED" 2>/dev/null; then new_version=1; fi

while read -r part file field flag limit; do
    ours="$WORK/ours" theirs="$THEIRS/$file"
    # The website never ends a text with an empty line, so a file with or without one is the same text.
    text=$(cat "$METADATA/$file" 2>/dev/null || true)
    if [ -n "$text" ]; then printf '%s\n' "$text"; fi > "$ours"
    if cmp -s "$ours" "$theirs"; then continue; fi

    base_hash=$(awk -v file="$file" '$2 == file { print $1 }' "$LAST_SYNCED" 2>/dev/null || true)
    # A new version can start without some of the texts, so an empty one there is not an edit. Neither is one
    # that was never synced.
    if [ "$(git hash-object --no-filters "$theirs")" = "$base_hash" ] ||
        { [ ! -s "$theirs" ] && { [ -n "$new_version" ] || [ -z "$base_hash" ]; }; }; then
        change="changed here"
        if ! is_editable "$part" "$file"; then change="changed here, and waits for the next version"; fi
    elif [ ! -s "$ours" ] || [ "$(git hash-object --no-filters "$ours")" = "$base_hash" ]; then
        change="changed on App Store Connect"
    else
        change="changed in both places"
    fi
    log_step "$file $change: [-App Store Connect-]{+here+}"
    git --no-pager diff --no-index --word-diff=plain -U0 "$theirs" "$ours" | tail -n +5 || true
    case "$change" in *waits*) waiting=1 ;; *) differs=1 ;; esac
    if [ -n "$CHECK" ]; then continue; fi

    mkdir -p "$(dirname "$METADATA/$file")"
    if [ "$change" = "changed on App Store Connect" ]; then
        cp "$theirs" "$METADATA/$file"
        continue
    elif [ "$change" = "changed in both places" ]; then
        # Without the last synced text, every difference is a conflict.
        git -C "$PROJECT_DIR" cat-file blob "$base_hash" > "$WORK/base" 2>/dev/null || : > "$WORK/base"
        if ! git merge-file -L here -L "last synced" -L "App Store Connect" "$METADATA/$file" "$WORK/base" "$theirs"; then
            conflicts="$conflicts $file"
            continue
        fi
        log_info "Merged both changes to $file."
    fi
    if is_editable "$part" "$file"; then
        echo "$part $file $flag $limit" >> "$WORK/send"
    else
        waiting=1
    fi
done <<< "$FIELDS"

if [ -n "$CHECK" ]; then
    if [ -n "$differs" ]; then fail "The files and App Store Connect differ. Run ./scripts/appstore-sync.sh to fix that."; fi
    if [ -n "$waiting" ]; then
        log_warn "The only differences are edits that wait for the next version."
    else
        log_info "Nothing has drifted."
    fi
    exit 0
fi

if [ -n "$conflicts" ]; then
    # The files now hold both texts, so the next run must not see the website's text as a new change.
    save_last_synced
    fail "Nothing was sent. Fix the conflict markers and run this again:$conflicts"
fi

if [ -n "$waiting" ] && [ -n "$FOR" ]; then
    fail "Nothing was sent. App Store Connect does not accept every edit for $FOR yet. See the lines that say an edit waits."
fi

while read -r part file flag limit; do
    length=$(jq -Rrs 'sub("\\s+$"; "") | length' "$METADATA/$file" 2>/dev/null || echo 0)
    if [ "$length" -eq 0 ]; then fail "Nothing was sent. $file is empty."; fi
    if [ "$length" -gt "$limit" ]; then fail "Nothing was sent. $file has $length characters, and Apple allows $limit."; fi
done < "$WORK/send"
if grep -q '^review ' "$WORK/send" && ! jq -e .id "$WORK/review.json" > /dev/null; then
    fail "Nothing was sent. Version $VERSION has no review contact. Add one on App Store Connect, because it is not in this repository."
fi

for part in app-info version review; do
    texts=()
    while read -r _ file flag _; do
        texts+=("$flag" "$(cat "$METADATA/$file")")
    done < <(grep "^$part " "$WORK/send" || true)
    if [ ${#texts[@]} -eq 0 ]; then continue; fi
    case "$part" in
        app-info) connect localizations update --app "$APP_ID" --app-info "$INFO_ID" --type app-info --locale "$LOCALE" "${texts[@]}" ;;
        version) connect localizations update --version "$VERSION_ID" --locale "$LOCALE" "${texts[@]}" ;;
        review) connect review details-update --id "$(jq -r .id "$WORK/review.json")" "${texts[@]}" ;;
    esac > /dev/null
done

if [ -s "$WORK/send" ]; then
    fetch
    while read -r part file rest; do
        if [ "$(cat "$METADATA/$file")" != "$(cat "$THEIRS/$file")" ]; then
            fail "App Store Connect does not show the new $file yet. Run this again in a minute."
        fi
        log_info "Sent $file."
    done < "$WORK/send"
fi

save_last_synced
if [ -n "$waiting" ]; then log_warn "Some edits wait for the next version. Run this again when it exists."; fi
if [ -n "$(git -C "$PROJECT_DIR" status --porcelain appstore)" ]; then
    log_info "Done. Commit the changes in appstore."
elif [ -z "$waiting" ]; then
    log_info "Done. Nothing has drifted."
fi
