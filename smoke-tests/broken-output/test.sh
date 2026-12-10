#!/usr/bin/env bash
#
# When smk cannot write its output, because the program reading it has exited, it stops the run
# as Ctrl-C does: no test is left running, teardown.sh still runs, and smk exits 1 with a sentence
# on stderr naming the error.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_suite_script teardown <<'SCRIPT'
touch "$TEARDOWN_MARKER"
SCRIPT
add_test slow <<'SCRIPT'
sleep 30
SCRIPT

teardown_marker="$SMK_TEST_DIR/teardown-ran"
set +e
(
    cd "$PROJECT_DIR"
    exec env TMPDIR="$RUNS_DIR" TEARDOWN_MARKER="$teardown_marker" "$SMK_UNDER_TEST" --lanes 2
) 2> "$STDERR_FILE" < /dev/null | true
SMK_EXIT="${PIPESTATUS[0]}"
set -e
: > "$STDOUT_FILE"

expect_exit 1
expect_stderr "smk: could not write to standard output (BrokenPipe), so it stopped the tests and ran teardown.sh."
if [ ! -f "$teardown_marker" ]; then
    fail "teardown.sh did not run"
fi
