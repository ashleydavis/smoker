#!/usr/bin/env bash
#
# Runs one of smoker's checks and, when it passes, records the check's baseline with what-changed,
# so the check is only run again once a file it watches changes. A failing check records nothing,
# so a broken tree is never marked as checked.
#
# See check.md.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

usage() {
    echo "Usage: scripts/check.sh <compile|test|smoke|coverage|windows>" >&2
    echo "Runs one check and records its what-changed baseline when it passes." >&2
}

if [ "$#" -ne 1 ]; then
    usage
    exit 2
fi

cd "$REPO_DIR"
case "$1" in
    compile)
        zig build compile
        ;;
    test)
        zig build test --summary all
        ;;
    smoke)
        "$SCRIPT_DIR/smoke-tests.sh" all
        ;;
    coverage)
        "$SCRIPT_DIR/coverage.sh" run
        ;;
    windows)
        "$SCRIPT_DIR/windows-checks.sh" wine
        ;;
    *)
        echo "There is no check called \"$1\"." >&2
        usage
        exit 2
        ;;
esac
what-changed baseline capture "$1"
