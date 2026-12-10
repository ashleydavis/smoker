#!/usr/bin/env bash
#
# Tests run side by side up to the lane count, each in its own lane, and never more at once. Each
# test records when it started and ended in microseconds, with perl because macOS's date has no
# sub-second format, and the test counts how many ran at the same time, so
# the check holds however slowly smk itself runs, as it does under kcov.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

for name in a b c d; do
    add_test "$name" <<'SCRIPT'
times_dir="$SMK_TEST_DIR/../.."
echo "$SMK_LANE" > "$times_dir/lane-of-$SMK_TEST_NAME"
perl -MTime::HiRes=time -e 'printf "%d\n", time() * 1e6' > "$times_dir/start-of-$SMK_TEST_NAME"
sleep 1
perl -MTime::HiRes=time -e 'printf "%d\n", time() * 1e6' > "$times_dir/end-of-$SMK_TEST_NAME"
SCRIPT
done

#
# Prints the most tests that were running at the same moment in the test runner directory $1.
#
most_at_once() {
    local test_runner_dir="$1"
    local most=0
    for start_file in "$test_runner_dir"/start-of-*; do
        local moment
        moment="$(cat "$start_file")"
        local running=0
        for name in a b c d; do
            if [ "$(cat "$test_runner_dir/start-of-$name")" -le "$moment" ] &&
                [ "$(cat "$test_runner_dir/end-of-$name")" -gt "$moment" ]; then
                running=$(( running + 1 ))
            fi
        done
        if [ "$running" -gt "$most" ]; then
            most="$running"
        fi
    done
    echo "$most"
}

run_smk --lanes 4 --keep
expect_exit 0
expect_stdout "smk: 4 tests in 4 lanes."
expect_stdout "The run's files are in "
test_runner_dir="$(list_test_runner_dirs)"
if [ "$(most_at_once "$test_runner_dir")" -ne 4 ]; then
    fail "four tests in four lanes did not all run at once"
fi
if [ "$(cat "$test_runner_dir"/lane-of-* | sort -u | wc -l | tr -d ' ')" -ne 4 ]; then
    fail "the four tests did not each get their own lane"
fi
if [ ! -d "$test_runner_dir/tests/a" ]; then
    fail "--keep did not keep the passed test's directory"
fi

rm -rf "$RUNS_DIR"/smk-*
run_smk_with_env SMK_LANES=2 -- --keep
expect_exit 0
expect_stdout "smk: 4 tests in 2 lanes."
if [ "$(most_at_once "$(list_test_runner_dirs)")" -ne 2 ]; then
    fail "four tests in two lanes did not run two at a time"
fi

write_config <<'CONFIG'
.{ .lanes = 3 }
CONFIG
run_smk a
expect_exit 0
expect_stdout "smk: 1 tests in 3 lanes."
