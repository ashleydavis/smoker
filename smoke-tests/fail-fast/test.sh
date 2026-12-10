#!/usr/bin/env bash
#
# With --fail-fast the first failure stops the running tests and starts no more.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test 1-fails <<'SCRIPT'
exit 1
SCRIPT
add_test 2-long <<'SCRIPT'
sleep 30
SCRIPT
add_test 3-waiting <<'SCRIPT'
exit 0
SCRIPT

run_smk --lanes 2 --fail-fast
expect_exit 1
expect_stdout "FAILED    1-fails (exit 1, "
expect_stdout "STOPPED   2-long ("
expect_stdout "Passed 0, failed 1, timed out 0, stopped 1, not run 1."
expect_stdout "Rerun the failures one at a time with: smk --lanes 1 1-fails"
