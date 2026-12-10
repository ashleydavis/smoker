#!/usr/bin/env bash
#
# When setup.sh fails no test runs, teardown.sh still runs, setup's log is printed and smk exits 1.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_suite_script setup <<'SCRIPT'
echo "the build broke"
exit 1
SCRIPT
add_suite_script teardown <<'SCRIPT'
echo "cleaned up"
exit 5
SCRIPT
add_test never-runs <<'SCRIPT'
exit 0
SCRIPT

run_smk
expect_exit 1
expect_stdout "FAILED    setup (exit 1, "
expect_stdout "the build broke"
expect_stdout "FAILED    teardown (exit 5, "
expect_stdout "cleaned up"
expect_stdout "Passed 0, failed 0, timed out 0, stopped 0, not run 1."
expect_stdout_lacks "never-runs ("
expect_stdout_lacks "Rerun the failures"
