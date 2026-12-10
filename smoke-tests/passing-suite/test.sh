#!/usr/bin/env bash
#
# A suite whose tests all pass: smk prints a PASSED line for each with the test's last lines of
# output under it, the list of results, the summary and exit code 0, and deletes the test runner directory.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test first <<'SCRIPT'
echo "first ran"
SCRIPT
add_test second <<'SCRIPT'
echo "second ran"
SCRIPT

run_smk
expect_exit 0
expect_stdout "PASSED    first ("
expect_stdout "PASSED    second ("
expect_stdout "Passed 2, failed 0, timed out 0, stopped 0, not run 0."
expect_stdout_lacks "Rerun the failures"
expect_stdout "    first ran"
expect_stdout "Passed (2):"
expect_stdout_lacks "Did not pass"
expect_stdout_lacks "====="
if [ -n "$(list_test_runner_dirs)" ]; then
    fail "the test runner directory was not deleted: $(list_test_runner_dirs)"
fi
