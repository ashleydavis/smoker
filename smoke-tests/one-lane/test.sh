#!/usr/bin/env bash
#
# With one lane, tests run one after another in the full view: a RUNNING line before each, then
# its output as it arrives, each line starting with the lane and the test, then its result line.
# The failure details at the end print the failed test's log again.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test first <<'SCRIPT'
echo "output of first"
SCRIPT
add_test second <<'SCRIPT'
echo "output of second"
exit 1
SCRIPT

run_smk --lanes 1
expect_exit 1
expect_stdout "RUNNING   first (lane 1)"
expect_stdout "[1 first] output of first"
expect_stdout "RUNNING   second (lane 1)"
expect_stdout "[1 second] output of second"
expect_stdout "===== FAILED    second (exit 1, "
first_line="$(grep -n 'output of first' "$STDOUT_FILE" | head -n 1 | cut -d: -f1)"
passed_line="$(grep -n 'PASSED    first' "$STDOUT_FILE" | head -n 1 | cut -d: -f1)"
if [ "$first_line" -ge "$passed_line" ]; then
    fail "the test's output did not come before its result line"
fi
