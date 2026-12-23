#!/usr/bin/env bash
#
# Checks smk's Windows build on Windows, in Git for Windows' bash: runs smk on two small suites
# whose tests pass, fail, leave a process running and time out, then checks what smk reported.
#
# See windows-checks.md.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CHECKS_DIR="$SCRIPT_DIR/windows-checks"

if [ "$#" -ne 0 ]; then
    echo "Usage: scripts/windows-checks.sh" >&2
    echo "Checks smk's Windows build, on Windows, in Git for Windows' bash." >&2
    exit 2
fi

#
# Where each run's output and exit code go.
#
WORK_DIR="$REPO_DIR/tmp/windows-checks"
rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR/temp"

#
# Prints why the check failed, then the output it was about, and exits 1.
#
fail() {
    echo "FAIL: $1" >&2
    echo "--- smk's output:" >&2
    cat "$2" >&2
    exit 1
}

#
# Fails unless the file $2 holds the text $1.
#
expect_text() {
    if ! grep -qF -- "$1" "$2"; then
        fail "smk's output does not contain: $1" "$2"
    fi
}

#
# Fails unless smk exited with $1 for the output in $2.
#
expect_exit_code() {
    if [ "$1" != "$3" ]; then
        fail "smk exited $3, expected $1" "$2"
    fi
}

#
# Checks the run of suite/: each test's result, and setup.sh and teardown.sh around them.
#
check_suite_run() {
    local output="$1"
    local exit_code="$2"
    expect_exit_code 1 "$output" "$exit_code"
    expect_text "PASSED    setup" "$output"
    expect_text "PASSED    1-passes" "$output"
    expect_text "FAILED    2-fails (exit 3," "$output"
    expect_text "FAILED    3-leftover (left processes running," "$output"
    expect_text "TIMED OUT 4-timeout (limit 2s," "$output"
    expect_text "PASSED    teardown" "$output"
    expect_text "Passed 1, failed 2, timed out 1, stopped 0, not run 0." "$output"
}

#
# Checks the run of service-suite/: its test passes and the sweep kills what setup.sh left.
#
check_service_run() {
    local output="$1"
    local exit_code="$2"
    expect_exit_code 1 "$output" "$exit_code"
    expect_text "PASSED    uses-service" "$output"
    expect_text "smk: processes the run started were still running after it ended." "$output"
}

SMK="${SMK_UNDER_TEST:-$REPO_DIR/zig-out/bin/smk.exe}"
"$SMK" --version
for suite in suite service-suite; do
    set +e
    TMPDIR="$WORK_DIR/temp" "$SMK" --suite "$CHECKS_DIR/$suite" --output full \
        > "$WORK_DIR/$suite.txt" 2>&1 < /dev/null
    echo "$?" > "$WORK_DIR/$suite-exit-code.txt"
    set -e
done

check_suite_run "$WORK_DIR/suite.txt" "$(cat "$WORK_DIR/suite-exit-code.txt")"
check_service_run "$WORK_DIR/service-suite.txt" "$(cat "$WORK_DIR/service-suite-exit-code.txt")"
echo "smk's Windows build passed every check."
