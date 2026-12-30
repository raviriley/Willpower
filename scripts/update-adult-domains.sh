#!/bin/bash
# Refresh Willpower/Resources/adult-domains.txt from StevenBlack/hosts (MIT license).
set -euo pipefail

cd "$(dirname "$0")/.."
source_url="https://raw.githubusercontent.com/StevenBlack/hosts/master/alternates/porn-only/hosts"
output="Willpower/Resources/adult-domains.txt"
hosts=$(mktemp)
trap 'rm -f "$hosts"' EXIT

curl --fail --silent --show-error --location --output "$hosts" "$source_url"
date=$(sed -n 's/^# Date: \([0-9]* [A-Za-z]* [0-9]*\).*/\1/p' "$hosts" | head -1)
domains=$(awk '$1 == "0.0.0.0" { print $2 }' "$hosts" |
    grep -E '^[a-z0-9]([a-z0-9._-]*[a-z0-9])?$' | grep -F . | LC_ALL=C sort -u)
count=$(printf '%s\n' "$domains" | wc -l | tr -d ' ')
if [ "$count" -lt 10000 ]; then
    echo "Only $count domains found; the source format may have changed. Nothing was written." >&2
    exit 1
fi

{
    echo "# Adult sites that Willpower's adult content filter blocks on the Mac."
    echo "# Source: StevenBlack/hosts, porn-only extension, $date (MIT license)."
    echo "# https://github.com/StevenBlack/hosts/blob/master/alternates/porn-only/hosts"
    echo "# Refresh with scripts/update-adult-domains.sh"
    printf '%s\n' "$domains"
} > "$output"
echo "Wrote $count domains to $output."
