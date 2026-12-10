#!/usr/bin/env bash
#
# setup.sh can start a service every test uses and leave it running; teardown.sh stops it. The
# run passes, and the service is gone when smk exits. A service that takes a moment to stop after
# teardown.sh signals it is given that moment. A service teardown.sh does not stop does not fail
# teardown.sh, but smk kills it once the run has ended and fails the run.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_suite_script setup <<'SCRIPT'
sleep 300 > /dev/null 2>&1 &
echo "$!" > "$SMK_RUN_DIR/service.pid"
echo "$!" > "$SERVICE_PID_FILE"
SCRIPT
add_suite_script teardown <<'SCRIPT'
service_pid="$(cat "$SMK_RUN_DIR/service.pid")"
kill "$service_pid"
while kill -0 "$service_pid" 2> /dev/null; do
    sleep 0.05
done
SCRIPT
add_test uses-service <<'SCRIPT'
kill -0 "$(cat "$SMK_RUN_DIR/service.pid")"
SCRIPT

service_pid_file="$SMK_TEST_DIR/service.pid"
run_smk_with_env SERVICE_PID_FILE="$service_pid_file" --
expect_exit 0
expect_stdout "PASSED    setup ("
expect_stdout "PASSED    uses-service ("
expect_stdout "PASSED    teardown ("
expect_process_ended "$(cat "$service_pid_file")"

cat > "$SUITE_DIR/setup.sh" <<'SCRIPT'
perl -e '$SIG{TERM} = sub { select(undef, undef, undef, 0.3); exit 0 }; sleep 300' > /dev/null 2>&1 &
echo "$!" > "$SMK_RUN_DIR/service.pid"
echo "$!" > "$SERVICE_PID_FILE"
SCRIPT
cat > "$SUITE_DIR/teardown.sh" <<'SCRIPT'
kill "$(cat "$SMK_RUN_DIR/service.pid")"
SCRIPT
slow_pid_file="$SMK_TEST_DIR/slow-service.pid"
run_smk_with_env SERVICE_PID_FILE="$slow_pid_file" --
expect_exit 0
expect_stdout "PASSED    teardown ("
expect_stdout_lacks "still running after it ended"
expect_process_ended "$(cat "$slow_pid_file")"

cat > "$SUITE_DIR/teardown.sh" <<'SCRIPT'
exit 0
SCRIPT
kept_pid_file="$SMK_TEST_DIR/kept-service.pid"
run_smk_with_env SERVICE_PID_FILE="$kept_pid_file" --
expect_exit 1
expect_stdout "PASSED    teardown ("
expect_stdout "smk: processes the run started were still running after it ended. smk killed them."
expect_process_ended "$(cat "$kept_pid_file")"
