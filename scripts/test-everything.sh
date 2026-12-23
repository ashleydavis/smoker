#!/usr/bin/env bash
#
# Runs every check whose watched files changed since it last passed, as what-changed reports them,
# one after another, stopping at the first failure. scripts/check.sh runs each one and records
# its baseline when it passes, so a check that has passed is not run again until its files change.
#
# See test-everything.md.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ "$#" -ne 1 ] || { [ "$1" != "run" ] && [ "$1" != "plan" ]; }; then
    echo "Usage: scripts/test-everything.sh run|plan" >&2
    echo "  run   run every check whose files changed since it last passed" >&2
    echo "  plan  print those checks and run none" >&2
    exit 2
fi

cd "$REPO_DIR"

#
# Asked in an assignment of its own, so a what-changed that fails or is missing stops the script.
# A failure inside the here-string below would go unseen and read as every check being up to date.
#
changed_targets="$(what-changed targets)"
targets=()
while IFS= read -r target; do
    if [ -n "$target" ]; then
        targets+=("$target")
    fi
done <<< "$changed_targets"

if [ "${#targets[@]}" -eq 0 ]; then
    echo "Every check is up to date."
    exit 0
fi

echo "Checks to run: ${targets[*]}"
if [ "$1" = "plan" ]; then
    exit 0
fi

for target in "${targets[@]}"; do
    echo "Running the $target check..."
    "$SCRIPT_DIR/check.sh" "$target"
done
echo "Every check passed."
