#!/usr/bin/env bash
#
# Runs smk under kcov, so a smoke test that runs this script instead of smk adds the lines it
# reached to the coverage report. Every argument goes to smk, and the exit code is smk's.
#
# See kcov-smk.md.
#
set -euo pipefail

if [ -z "${SMK_COVERAGE_DIR:-}" ] || [ -z "${SMK_BINARY:-}" ] || [ -z "${SMK_SOURCE_DIR:-}" ]; then
    echo "Usage: SMK_COVERAGE_DIR=<dir> SMK_BINARY=<smk> SMK_SOURCE_DIR=<src> kcov-smk.sh [smk arguments]" >&2
    echo "scripts/coverage.sh sets all three. Run that instead." >&2
    exit 2
fi

run_dir="$(mktemp -d "$SMK_COVERAGE_DIR/run-XXXXXX")"
exec kcov --include-path="$SMK_SOURCE_DIR" --exclude-pattern=.test.zig --skip-solibs "$run_dir" "$SMK_BINARY" "$@"
