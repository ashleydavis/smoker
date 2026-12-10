#!/usr/bin/env bash
#
# A test whose EXIT trap kills a process it started, without waiting for it to end, passes: smk
# gives the process a moment to finish exiting before counting it as left running. smk keeps
# copying output meanwhile, so a process that writes more than a pipe holds as it stops does not
# block on the full pipe and get counted as left running.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test cleans-up <<'SCRIPT'
perl -e '$SIG{TERM} = sub { select(undef, undef, undef, 0.1); exit 0 }; sleep 300' &
server_pid=$!
trap 'kill "$server_pid"' EXIT
sleep 0.2
SCRIPT

run_smk
expect_exit 0
expect_stdout "PASSED    cleans-up ("

expect_stdout_lacks "still running after it ended"

cat > "$SUITE_DIR/cleans-up/test.sh" <<'SCRIPT'
perl -e '$SIG{TERM} = sub { $| = 1; print "x" x 300000; print "\nstopped\n"; exit 0 }; sleep 300' &
server_pid=$!
trap 'kill "$server_pid"' EXIT
sleep 0.2
SCRIPT
run_smk
expect_exit 0
expect_stdout "PASSED    cleans-up ("
expect_stdout_lacks "still running after it ended"
