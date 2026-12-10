#!/usr/bin/env bash
#
# SIGINT (Ctrl-C) stops the running tests with SIGTERM, starts no more, still runs teardown.sh to
# the end and exits 130. SIGTERM, which a cancelled CI job sends, SIGHUP, which a closed terminal
# sends, and SIGQUIT do the same. On Linux, where smk runs the suite in a process of its own, a
# SIGKILL to smk, which cannot be caught, still stops the run there the same way, even when smk
# was started with SIGTERM ignored. A signal smk
# was started with ignored, as `nohup` starts it with SIGHUP, stays ignored and the run goes on.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_suite_script teardown <<'SCRIPT'
sleep 1
echo "teardown finished" > "$SMK_RUN_DIR/../teardown-finished"
SCRIPT
add_test 1-running <<'SCRIPT'
touch "$SMK_TEST_DIR/../../started"
sleep 30
SCRIPT
add_test 2-waiting <<'SCRIPT'
exit 0
SCRIPT

#
# Starts the smk under test in the background, waits for the first test to start, sends it
# signal $1 and waits for smk to exit.
#
interrupt_run() {
    rm -rf "$RUNS_DIR"/smk-*
    (cd "$PROJECT_DIR" && export TMPDIR="$RUNS_DIR" && exec_with_default_signals "$SMK_UNDER_TEST" --lanes 1 --keep) \
        > "$STDOUT_FILE" 2> "$STDERR_FILE" < /dev/null &
    local launched_pid=$!
    wait_for_file "$RUNS_DIR/smk-*/started" 30
    kill "-$1" "$(smk_pid_of "$launched_pid")"
    set +e
    wait "$launched_pid"
    SMK_EXIT=$?
    set -e
}

interrupt_run INT
expect_exit 130
expect_stdout "STOPPED   1-running ("
expect_stdout "PASSED    teardown ("
expect_stdout "Passed 0, failed 0, timed out 0, stopped 1, not run 1."
if [ ! -f "$(list_test_runner_dirs)/teardown-finished" ]; then
    fail "teardown.sh did not run to the end"
fi

interrupt_run TERM
expect_exit 130
expect_stdout "STOPPED   1-running ("

interrupt_run HUP
expect_exit 130
expect_stdout "STOPPED   1-running ("

interrupt_run QUIT
expect_exit 130
expect_stdout "STOPPED   1-running ("

#
# smk is started with SIGTERM ignored here, which must not stop the run's process from stopping.
#
if [ "$(uname)" = "Linux" ]; then
    rm -rf "$RUNS_DIR"/smk-*
    (
        cd "$PROJECT_DIR"
        export TMPDIR="$RUNS_DIR"
        exec perl -e '$SIG{TERM} = "IGNORE"; exec { $ARGV[0] } @ARGV' "$SMK_UNDER_TEST" \
            --lanes 1 --keep
    ) > "$STDOUT_FILE" 2> "$STDERR_FILE" < /dev/null &
    launched_pid=$!
    wait_for_file "$RUNS_DIR/smk-*/started" 30
    kill -KILL "$(smk_pid_of "$launched_pid")"
    set +e
    wait "$launched_pid"
    set -e
    wait_for_file "$(list_test_runner_dirs)/teardown-finished" 30
    waited=0
    while ! grep -q "^Passed " "$STDOUT_FILE"; do
        if [ "$waited" -ge 100 ]; then
            fail "the run did not finish after smk was killed"
        fi
        sleep 0.1
        waited=$(( waited + 1 ))
    done
    expect_stdout "STOPPED   1-running ("
    expect_stdout "Passed 0, failed 0, timed out 0, stopped 1, not run 1."
fi

add_test 3-outlasts-hangup <<'SCRIPT'
touch "$SMK_TEST_DIR/../../hangup-test-started"
sleep 1
SCRIPT
rm -rf "$RUNS_DIR"/smk-*
(
    cd "$PROJECT_DIR"
    export TMPDIR="$RUNS_DIR"
    exec perl -e '$SIG{HUP} = "IGNORE"; exec { $ARGV[0] } @ARGV' "$SMK_UNDER_TEST" --lanes 1 \
        3-outlasts-hangup
) > "$STDOUT_FILE" 2> "$STDERR_FILE" < /dev/null &
launched_pid=$!
wait_for_file "$RUNS_DIR/smk-*/hangup-test-started" 30
kill -HUP "$(smk_pid_of "$launched_pid")"
set +e
wait "$launched_pid"
SMK_EXIT=$?
set -e
expect_exit 0
expect_stdout "PASSED    3-outlasts-hangup ("
