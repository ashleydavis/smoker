#!/usr/bin/env bash
#
# An error smk cannot carry on from, hit while tests run, stops every running test and what it
# left, still runs teardown.sh, and then stops smk with a sentence naming the error. Here a test
# makes the run's tests directory read-only, so smk cannot make the next test's directory.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_suite_script teardown <<'SCRIPT'
touch "$TEARDOWN_MARKER"
SCRIPT
add_test 1-long <<'SCRIPT'
echo "$$" > "$LONG_PID_FILE"
sleep 300
SCRIPT
add_test 2-breaker <<'SCRIPT'
while [ ! -s "$LONG_PID_FILE" ]; do
    sleep 0.05
done
chmod 0555 "$SMK_TEST_DIR/.."
SCRIPT
add_test 3-never-starts <<'SCRIPT'
exit 0
SCRIPT

teardown_marker="$SMK_TEST_DIR/teardown-ran"
long_pid_file="$SMK_TEST_DIR/long.pid"
run_smk_with_env TEARDOWN_MARKER="$teardown_marker" LONG_PID_FILE="$long_pid_file" -- --lanes 2
chmod 0755 "$(list_test_runner_dirs)/tests"

expect_exit 1
expect_stderr "smk stopped: AccessDenied while running the tests."
expect_process_ended "$(cat "$long_pid_file")"
if [ ! -f "$teardown_marker" ]; then
    fail "teardown.sh did not run"
fi
