#!/usr/bin/env bash
#
# Each test gets the SMK_ variables, a TMPDIR inside its own directory, its directory as its
# working directory and /dev/null as stdin; smoke.zon's env adds variables and env_removed takes
# them away; the rest of smk's environment passes through.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

write_config <<'CONFIG'
.{
    .env = .{ .{ .name = "FROM_CONFIG", .value = "configured" } },
    .env_removed = .{ "LEAKY_SETTING" },
}
CONFIG
add_test inspect <<'SCRIPT'
{
    echo "name=$SMK_TEST_NAME"
    echo "test_dir=$SMK_TEST_DIR"
    echo "source_dir=$SMK_TEST_SOURCE_DIR"
    echo "suite_dir=$SMK_SUITE_DIR"
    echo "run_dir=$SMK_RUN_DIR"
    echo "run_id=$SMK_RUN_ID"
    echo "lane=$SMK_LANE"
    echo "tmpdir=$TMPDIR"
    echo "pwd=$(pwd)"
    echo "from_config=$FROM_CONFIG"
    echo "leaky=${LEAKY_SETTING:-unset}"
    echo "passed_through=$PASSED_THROUGH"
    echo "stdin=$(cat)"
} > "$SMK_TEST_DIR/../../environment.txt"
SCRIPT

run_smk_with_env LEAKY_SETTING=leaked PASSED_THROUGH=yes -- --keep
expect_exit 0
test_runner_dir="$(list_test_runner_dirs)"
test_dir="$test_runner_dir/tests/inspect"
environment="$test_runner_dir/environment.txt"

#
# Fails unless the line $1 is in the environment the inner test recorded.
#
expect_line() {
    if ! grep -qxF -- "$1" "$environment"; then
        fail "the test's environment lacks $1: $(cat "$environment")"
    fi
}

expect_line "name=inspect"
expect_line "test_dir=$test_dir"
expect_line "source_dir=$SUITE_DIR/inspect"
expect_line "suite_dir=$SUITE_DIR"
expect_line "run_dir=$test_runner_dir/setup"
expect_line "lane=1"
expect_line "tmpdir=$test_dir/tmp"
expect_line "pwd=$test_dir"
expect_line "from_config=configured"
expect_line "leaky=unset"
expect_line "passed_through=yes"
expect_line "stdin="
run_id="$(grep '^run_id=' "$environment" | cut -d= -f2)"
if ! [[ "$run_id" =~ ^[0-9]{8}-[0-9]{6}-[0-9a-f]{4}-1$ ]]; then
    fail "SMK_RUN_ID is not a run id with the copy number after it: $run_id"
fi
if [ "$(basename "$test_runner_dir")" != "smk-${run_id%-1}" ]; then
    fail "the test runner directory is not named after the run id"
fi

#
# When TMPDIR reaches the test runner directories through a symbolic link, as macOS's /var does, a test's
# working directory keeps the form SMK_TEST_DIR gives.
#
rm -r "$test_runner_dir"
ln -s "$RUNS_DIR" "$SMK_TEST_DIR/linked-runs"
run_smk_with_env TMPDIR="$SMK_TEST_DIR/linked-runs" -- --keep
expect_exit 0
linked_test_runner_dir="$SMK_TEST_DIR/linked-runs/$(basename "$(list_test_runner_dirs)")"
environment="$linked_test_runner_dir/environment.txt"
expect_line "test_dir=$linked_test_runner_dir/tests/inspect"
expect_line "pwd=$linked_test_runner_dir/tests/inspect"

#
# A relative TMPDIR is taken from smk's working directory.
#
run_smk_with_env TMPDIR=relative-runs -- --keep
expect_exit 0
if ! compgen -G "$PROJECT_DIR/relative-runs/smk-*" > /dev/null; then
    fail "a relative TMPDIR did not put the test runner directory under the working directory"
fi
