#!/usr/bin/env bash
#
# SIGINT while setup.sh runs stops setup, runs no test, still runs teardown.sh and exits 130.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_suite_script setup <<'SCRIPT'
touch "$SMK_RUN_DIR/../setup-started"
sleep 30
SCRIPT
add_suite_script teardown <<'SCRIPT'
echo "teardown ran"
SCRIPT
add_test never-runs <<'SCRIPT'
exit 0
SCRIPT

(cd "$PROJECT_DIR" && export TMPDIR="$RUNS_DIR" && exec_with_default_signals "$SMK_UNDER_TEST") \
    > "$STDOUT_FILE" 2> "$STDERR_FILE" < /dev/null &
launched_pid=$!
wait_for_file "$RUNS_DIR/smk-*/setup-started" 30
kill -INT "$(smk_pid_of "$launched_pid")"
set +e
wait "$launched_pid"
SMK_EXIT=$?
set -e

expect_exit 130
expect_stdout "STOPPED   setup ("
expect_stdout "PASSED    teardown ("
expect_stdout "Passed 0, failed 0, timed out 0, stopped 0, not run 1."
