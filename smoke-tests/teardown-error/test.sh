#!/usr/bin/env bash
#
# An error that stops smk while it runs teardown.sh still lets the final sweep kill what the run
# left running, here a service setup.sh started, and smk then stops with the error. A test makes
# the suite directory unreadable, so smk cannot look for teardown.sh.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_suite_script setup <<'SCRIPT'
sleep 300 > /dev/null 2>&1 &
echo "$!" > "$SERVICE_PID_FILE"
SCRIPT
add_suite_script teardown <<'SCRIPT'
exit 0
SCRIPT
add_test locks-suite <<'SCRIPT'
chmod 0000 "$SMK_SUITE_DIR"
SCRIPT

service_pid_file="$SMK_TEST_DIR/service.pid"
run_smk_with_env SERVICE_PID_FILE="$service_pid_file" --
chmod 0755 "$SUITE_DIR"

expect_exit 1
expect_stderr "smk stopped: AccessDenied while running teardown.sh."
expect_process_ended "$(cat "$service_pid_file")"
