#!/usr/bin/env bash
#
# A process that leaves the test's process group with setsid, and keeps the test's output pipe
# open, is still found by the test's SMK_TEST_DIR in its environment. smk kills it, fails the test
# and does not wait on the pipe the process held. setup.sh may leave a process running, but smk
# kills it, and fails the run, if it is still running once the run has ended. On Linux smk also
# finds a process that cleared its environment, as the parent it is left with.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

#
# Starts a process in a session of its own that writes its pid to $1 and then sleeps, and waits
# until the pid is written.
#
escaper_script() {
    cat <<'SCRIPT'
perl -e 'use POSIX; POSIX::setsid(); open(my $f, ">", $ARGV[0]); print $f "$$\n"; close($f); sleep 300;' \
    "$ESCAPED_PID_FILE" &
while [ ! -s "$ESCAPED_PID_FILE" ]; do
    sleep 0.05
done
echo "started an escaped process"
SCRIPT
}

escaper_script | add_test escaper
test_pid_file="$SMK_TEST_DIR/test-escaper.pid"
run_smk_with_env ESCAPED_PID_FILE="$test_pid_file" -- --lanes 1
expect_exit 1
expect_stdout "FAILED    escaper (left processes running, "
expect_stdout "started an escaped process"
expect_stdout "smk: processes this job started were still running after it ended. smk killed them."
expect_process_ended "$(cat "$test_pid_file")"

rm -r "$SUITE_DIR/escaper"
add_test never-escapes <<'SCRIPT'
exit 0
SCRIPT

#
# setup.sh may leave a process running, for the tests to use and teardown.sh to stop. With no
# teardown.sh to stop it, smk kills it once the run has ended and fails the run.
#
escaper_script | add_suite_script setup
setup_pid_file="$SMK_TEST_DIR/setup-escaper.pid"
run_smk_with_env ESCAPED_PID_FILE="$setup_pid_file" --
expect_exit 1
expect_stdout "PASSED    setup ("
expect_stdout "PASSED    never-escapes ("
expect_stdout "smk: processes the run started were still running after it ended. smk killed them."
expect_process_ended "$(cat "$setup_pid_file")"

#
# A process that clears its environment as well as leaving the group has no SMK_TEST_DIR to be
# found by. smk does not wait on the output pipe it holds: it gives up on the pipe after a short
# wait. On Linux smk is the process's parent once the test exits, so the sweep at the end of the
# run kills it and fails the run. macOS has no way to find it, so there the test ends it itself.
#
rm "$SUITE_DIR/setup.sh"
cat > "$SUITE_DIR/never-escapes/test.sh" <<'SCRIPT'
env -i /usr/bin/env perl -e 'use POSIX; POSIX::setsid(); open(my $f, ">", $ARGV[0]); print $f "$$\n"; close($f); sleep 300;' \
    "$ESCAPED_PID_FILE" &
while [ ! -s "$ESCAPED_PID_FILE" ]; do
    sleep 0.05
done
echo "started a process with no environment"
SCRIPT
hidden_pid_file="$SMK_TEST_DIR/hidden-escaper.pid"
run_smk_with_env ESCAPED_PID_FILE="$hidden_pid_file" --
hidden_pid="$(cat "$hidden_pid_file")"
if [ "$(uname)" = "Linux" ]; then
    expect_exit 1
    expect_stdout "smk: processes the run started were still running after it ended. smk killed them."
    expect_process_ended "$hidden_pid"
else
    kill "$hidden_pid"
    expect_exit 0
fi
expect_stdout "PASSED    never-escapes ("

#
# A hidden process that keeps writing to the output pipe cannot hold up smk either: smk stops
# copying the output after two seconds and says so. The process ignores SIGPIPE, so closing the
# pipe does not end it, and on Linux the final sweep has to.
#
cat > "$SUITE_DIR/never-escapes/test.sh" <<'SCRIPT'
env -i /usr/bin/env perl -e 'use POSIX; POSIX::setsid(); open(my $f, ">", $ARGV[0]); print $f "$$\n"; close($f); $SIG{PIPE} = "IGNORE"; $| = 1; while (1) { print "x\n"; select(undef, undef, undef, 0.05); }' \
    "$ESCAPED_PID_FILE" &
while [ ! -s "$ESCAPED_PID_FILE" ]; do
    sleep 0.05
done
SCRIPT
chatty_pid_file="$SMK_TEST_DIR/chatty-escaper.pid"
run_smk_with_env ESCAPED_PID_FILE="$chatty_pid_file" -- --lanes 1
chatty_pid="$(cat "$chatty_pid_file")"
if [ "$(uname)" = "Linux" ]; then
    expect_exit 1
    expect_process_ended "$chatty_pid"
else
    kill "$chatty_pid"
    expect_exit 0
fi
expect_stdout "smk: a process was still writing to this job's output 2 seconds after the job ended, so smk stopped copying it."
