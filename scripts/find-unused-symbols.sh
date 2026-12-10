#!/usr/bin/env bash
# Lists Swift declarations whose name appears exactly once (the declaration) across all Swift sources.
# Usage: scripts/find-unused-symbols.sh [repo-root]
# Protocol and delegate methods (for example applicationWillTerminate) are expected in the output.
set -euo pipefail
root="${1:-.}"
cd "$root"
files=$(git ls-files '*.swift')
# shellcheck disable=SC2086
grep -hoE '(func|var|let|case|struct|enum|class|actor|typealias) +[A-Za-z_][A-Za-z0-9_]*' $files \
	| awk '{print $2}' | sort -u \
	| while read -r name; do
		[ ${#name} -lt 4 ] && continue
		# shellcheck disable=SC2086
		n=$(grep -ow -- "$name" $files | wc -l | tr -d ' ')
		if [ "$n" -le 1 ]; then
			# shellcheck disable=SC2086
			loc=$(grep -nw -- "$name" $files | head -1 | cut -d: -f1,2)
			echo "$name	$loc"
		fi
	done
