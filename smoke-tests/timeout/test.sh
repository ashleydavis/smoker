#!/usr/bin/env bash
#
# A test past its timeout is stopped with SIGTERM and reported as timed out with its limit. The
# timeout comes from smoke.zon's test_timeouts, from --timeout, or from SMK_TIMEOUT_SECONDS. A
# process of the test that takes a moment to stop after SIGTERM keeps the grace period SIGTERM
# began, even when the test's main process ends first. A process that left the test's process
# group gets SIGTERM too.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

write_config <<'CONFIG'
.{
    .timeout_seconds = 60,
    .test_timeouts = .{ .{ .name = "slow", .seconds = 1 } },
}
CONFIG
add_test slow <<'SCRIPT'
sleep 30
SCRIPT
add_test quick <<'SCRIPT'
exit 0
SCRIPT

run_smk
expect_exit 1
expect_stdout "TIMED OUT slow (limit 1s, "
expect_stdout "PASSED    quick ("
expect_stdout "Passed 1, failed 0, timed out 1, stopped 0, not run 0."
expect_stdout "Rerun the failures one at a time with: smk --lanes 1 slow"
expect_stdout_lacks "still running after it ended"

run_smk --timeout 2 slow
expect_exit 1
expect_stdout "TIMED OUT slow (limit 2s, "

run_smk_with_env SMK_TIMEOUT_SECONDS=1 -- slow
expect_exit 1
expect_stdout "TIMED OUT slow (limit 1s, "

cat > "$SUITE_DIR/slow/test.sh" <<'SCRIPT'
perl -e '$SIG{TERM} = sub { select(undef, undef, undef, 1); open(my $f, ">", $ARGV[0]); print $f "stopped\n"; close($f); exit 0 }; sleep 300' \
    "$STOPPED_FILE" &
sleep 30
SCRIPT
stopped_file="$SMK_TEST_DIR/stopped.txt"
run_smk_with_env STOPPED_FILE="$stopped_file" -- slow
expect_exit 1
expect_stdout "TIMED OUT slow (limit 1s, "
if [ ! -s "$stopped_file" ]; then
    fail "the test's process was killed before it finished stopping"
fi

cat > "$SUITE_DIR/slow/test.sh" <<'SCRIPT'
perl -e 'use POSIX; POSIX::setsid(); $SIG{TERM} = sub { open(my $f, ">", $ARGV[0]); print $f "stopped\n"; close($f); exit 0 }; sleep 300' \
    "$STOPPED_FILE" &
sleep 30
SCRIPT
escaped_file="$SMK_TEST_DIR/escaped-stopped.txt"
run_smk_with_env STOPPED_FILE="$escaped_file" -- slow
expect_exit 1
expect_stdout "TIMED OUT slow (limit 1s, "
if [ ! -s "$escaped_file" ]; then
    fail "the process that left the test's group did not get SIGTERM"
fi
