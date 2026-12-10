#!/usr/bin/env bash
#
# A test that ignores SIGTERM after its timeout is killed with SIGKILL once the ten second grace
# period ends, so a hung test cannot hold a run forever.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

write_config <<'CONFIG'
.{ .timeout_seconds = 1 }
CONFIG
add_test stubborn <<'SCRIPT'
trap '' TERM
echo "ignoring SIGTERM"
while true; do
    sleep 0.2
done
SCRIPT

started_at="$(date +%s)"
run_smk
finished_at="$(date +%s)"
expect_exit 1
expect_stdout "TIMED OUT stubborn (limit 1s, "
expect_stdout "ignoring SIGTERM"
if [ "$(( finished_at - started_at ))" -lt 10 ]; then
    fail "smk did not wait out the grace period before SIGKILL"
fi
