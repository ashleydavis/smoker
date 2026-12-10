#!/usr/bin/env bash
#
# A child smk had before its run began, such as a mock server a CI script started before running
# smk in its place, is not the run's: the run passes and the child keeps running. Nor is what that
# child starts: here it starts a process and exits at once, as a program that turns itself into a
# daemon does, and the process keeps running too.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

#
# Under the coverage wrapper the smk being measured is kcov's child, so the background process
# below would be kcov's child and not smk's, and kcov waits for every child it has. The check
# means nothing there; a unit test covers the code that leaves inherited children alone.
#
if [ "$(basename "$SMK_UNDER_TEST")" = "kcov-smk.sh" ]; then
    echo "smk runs under kcov, which would own the inherited child, so there is nothing to check."
    exit 0
fi

add_test version <<'SCRIPT'
sleep 2
SCRIPT

child_pid_file="$SMK_TEST_DIR/child.pid"
grandchild_pid_file="$SMK_TEST_DIR/grandchild.pid"
set +e
(
    cd "$PROJECT_DIR"
    exec env TMPDIR="$RUNS_DIR" CHILD_PID_FILE="$child_pid_file" \
        GRANDCHILD_PID_FILE="$grandchild_pid_file" SMK_UNDER_TEST="$SMK_UNDER_TEST" \
        bash -c '
            sleep 300 &
            echo "$!" > "$CHILD_PID_FILE"
            (sleep 300 & echo "$!" > "$GRANDCHILD_PID_FILE") &
            exec "$SMK_UNDER_TEST"'
) > "$STDOUT_FILE" 2> "$STDERR_FILE" < /dev/null
SMK_EXIT=$?
set -e

child_pid="$(cat "$child_pid_file")"
grandchild_pid="$(cat "$grandchild_pid_file")"
if ! kill -0 "$child_pid" 2> /dev/null; then
    fail "smk killed the child it had before the run began"
fi
if ! kill -0 "$grandchild_pid" 2> /dev/null; then
    fail "smk killed a process started by the child it had before the run began"
fi
kill "$child_pid" "$grandchild_pid"
expect_exit 0
expect_stdout "PASSED    version ("
expect_stdout_lacks "still running after it ended"
