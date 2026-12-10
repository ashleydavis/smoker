#!/usr/bin/env bash
#
# The example projects in examples/ work when smk runs them, so the examples the README points to
# always work. The quick example runs; the long one is only listed, because its tests take half a
# minute. Each project is copied into this test's directory first, so the run writes nothing into
# the repository.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

quick_dir="$SMK_TEST_DIR/quick"
cp -R "$SMK_SUITE_DIR/../examples/quick" "$quick_dir"

run_smk_in "$quick_dir"
expect_exit 0
expect_stdout "PASSED    setup ("
expect_stdout "PASSED    hello ("
expect_stdout "    greet 1.0.0"
expect_stdout_lacks "Did not pass"

run_smk_in "$quick_dir" --repeat 2
expect_exit 0
expect_stdout_lacks "Did not pass"

long_dir="$SMK_TEST_DIR/long"
cp -R "$SMK_SUITE_DIR/../examples/long" "$long_dir"

run_smk_in "$long_dir" --list
expect_exit 0
expect_stdout "accounts-create"
expect_stdout "search-update"
test_count="$(wc -l < "$STDOUT_FILE" | tr -d ' ')"
if [ "$test_count" != "25" ]; then
    fail "the long example lists $test_count tests, expected 25"
fi
