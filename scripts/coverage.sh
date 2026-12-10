#!/usr/bin/env bash
#
# Measures smk's line coverage: runs the unit tests and smk's smoke tests under kcov, merges the
# two and fails unless every line of smk's code in src/ ran. The unit tests' own files are left
# out, because what they measure is smk. The uncovered lines, if any, are printed as
# file:line.
#
# See coverage.md.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COVERAGE_DIR="$REPO_DIR/tmp/coverage"

if [ "$#" -ne 1 ] || [ "$1" != "run" ]; then
    echo "Usage: scripts/coverage.sh run" >&2
    echo "Runs the unit and smoke tests under kcov and fails below 100% line coverage." >&2
    echo "The report is written to tmp/coverage/merged/index.html." >&2
    exit 2
fi

cd "$REPO_DIR"
rm -rf "$COVERAGE_DIR"
mkdir -p "$COVERAGE_DIR/smoke"

zig build -Dcoverage=true

echo "Running the unit tests under kcov..."
kcov --include-path="$REPO_DIR/src" --exclude-pattern=.test.zig "$COVERAGE_DIR/unit" "$REPO_DIR/zig-out/bin/unit-tests"

echo "Running the smoke tests under kcov..."
SMK_COVERAGE_DIR="$COVERAGE_DIR/smoke" \
    SMK_BINARY="$REPO_DIR/zig-out/bin/smk" \
    SMK_SOURCE_DIR="$REPO_DIR/src" \
    SMK_UNDER_TEST="$SCRIPT_DIR/kcov-smk.sh" \
    "$SCRIPT_DIR/smoke-tests.sh" all

kcov --merge "$COVERAGE_DIR/merged" "$COVERAGE_DIR/unit" "$COVERAGE_DIR"/smoke/run-*

report="$COVERAGE_DIR/merged/kcov-merged"
percent="$(grep -o '"percent_covered": "[0-9.]*"' "$report/coverage.json" | tail -n 1 | grep -o '[0-9.]*')"
echo "Line coverage: $percent%. Report: $report/index.html"

#
# Prints file:line for every line no run reached, from kcov's Cobertura report.
#
uncovered="$(awk '
    /<class / {
        match($0, /filename="[^"]*"/)
        file = substr($0, RSTART + 10, RLENGTH - 11)
    }
    /<line / && /hits="0"/ {
        match($0, /number="[0-9]*"/)
        print file ":" substr($0, RSTART + 8, RLENGTH - 9)
    }
' "$report/cobertura.xml" | sort -u)"

if [ -n "$uncovered" ]; then
    echo "Lines no test reached:"
    echo "$uncovered"
    exit 1
fi
