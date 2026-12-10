#!/usr/bin/env bash
#
# --repeat starts copies of each test at the same time, each in its own directory with its own
# SMK_RUN_ID, even with fewer lanes than copies. A test that writes to a fixed shared path collides
# with its own copy, which is what --repeat is for.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test isolated <<'SCRIPT'
echo "$SMK_RUN_ID" > "$SMK_TEST_DIR/run-id"
echo "$SMK_TEST_DIR" > "$SMK_TEST_DIR/../../dir-of-$SMK_RUN_ID"
sleep 1
SCRIPT
add_test shared-path <<'SCRIPT'
lock="$SMK_TEST_DIR/../../shared.lock"
if ! mkdir "$lock" 2> /dev/null; then
    echo "another copy holds $lock"
    exit 1
fi
sleep 1
rmdir "$lock"
SCRIPT

run_smk --repeat 2 --lanes 1 --keep isolated
expect_exit 0
expect_stdout "smk: 2 tests in 2 lanes."
expect_stdout "PASSED    isolated#1 ("
expect_stdout "PASSED    isolated#2 ("
test_runner_dir="$(list_test_runner_dirs)"
if [ ! -d "$test_runner_dir/tests/isolated-copy-1" ] || [ ! -d "$test_runner_dir/tests/isolated-copy-2" ]; then
    fail "the copies did not get their own directories"
fi
if [ "$(cat "$test_runner_dir"/dir-of-* | sort -u | wc -l | tr -d ' ')" -ne 2 ]; then
    fail "the copies did not get their own SMK_RUN_ID"
fi

rm -rf "$RUNS_DIR"/smk-*
run_smk --repeat 2 shared-path
expect_exit 1
expect_stdout "another copy holds"
expect_stdout "Rerun the failures one at a time with: smk --lanes 1 shared-path"
