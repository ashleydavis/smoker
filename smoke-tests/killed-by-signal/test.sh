#!/usr/bin/env bash
#
# A test killed by a signal fails, and its result line names the signal.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test self-killer <<'SCRIPT'
kill -KILL $$
SCRIPT

run_smk
expect_exit 1
expect_stdout "FAILED    self-killer (killed by signal 9, "
