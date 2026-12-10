#!/usr/bin/env bash
#
# Builds smk and runs smk's own smoke tests with it. The tests run the smk named by
# SMK_UNDER_TEST, which is the build this script makes unless the caller sets it, as
# scripts/coverage.sh does to run the tests against smk under kcov.
#
# See smoke-tests.md.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ "$#" -eq 0 ]; then
    echo "Usage: scripts/smoke-tests.sh all|<smk options and selection>" >&2
    echo "Runs smk's smoke tests. 'all' runs every test; anything else is passed to smk." >&2
    exit 2
fi

arguments=("$@")
if [ "$1" = "all" ]; then
    arguments=("${@:2}")
fi

if [ -z "${SMK_UNDER_TEST:-}" ]; then
    (cd "$REPO_DIR" && zig build)
    export SMK_UNDER_TEST="$REPO_DIR/zig-out/bin/smk"
fi

#
# Test runner directories go in the repository's tmp/, beside the rest of its build output, rather than in
# the system's temporary directory.
#
export TMPDIR="$REPO_DIR/tmp/smoke-runs"
mkdir -p "$TMPDIR"

#
# The `+` form expands an empty array to nothing; bash 3.2, which macOS ships, treats a plain
# expansion of an empty array as an unset variable under `set -u`.
#
exec "$REPO_DIR/zig-out/bin/smk" --suite "$REPO_DIR/smoke-tests" ${arguments[@]+"${arguments[@]}"}
