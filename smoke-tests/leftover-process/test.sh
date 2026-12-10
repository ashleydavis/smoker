#!/usr/bin/env bash
#
# A test that exits while a process it started is still running fails, its log says so, and smk
# kills the process.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test leaky <<'SCRIPT'
sleep 60 &
echo "$!" > "$SMK_TEST_DIR/leaked.pid"
SCRIPT

run_smk
expect_exit 1
expect_stdout "FAILED    leaky (left processes running, "
expect_stdout "smk: processes this job started were still running after it ended. smk killed them."

leaked_pid="$(cat "$(list_test_runner_dirs)/tests/leaky/leaked.pid")"
expect_process_ended "$leaked_pid"
