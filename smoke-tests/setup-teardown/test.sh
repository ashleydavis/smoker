#!/usr/bin/env bash
#
# setup.sh runs once before the tests in the suite directory and builds into SMK_RUN_DIR, the
# tests read what it built, and teardown.sh runs once after them. With one lane their output is
# shown too.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_suite_script setup <<'SCRIPT'
echo "built by setup" > "$SMK_RUN_DIR/artefact.txt"
echo "setup ran in $(pwd) for run $SMK_RUN_ID"
SCRIPT
add_suite_script teardown <<'SCRIPT'
echo "teardown ran"
echo "teardown ran" > "$SMK_RUN_DIR/../teardown-ran"
SCRIPT
for name in reader-one reader-two; do
    add_test "$name" <<'SCRIPT'
grep -q "built by setup" "$SMK_RUN_DIR/artefact.txt"
SCRIPT
done

run_smk --keep
expect_exit 0
expect_stdout "PASSED    setup ("
expect_stdout "PASSED    reader-one ("
expect_stdout "PASSED    reader-two ("
expect_stdout "PASSED    teardown ("
expect_stdout "Passed 2, failed 0"
test_runner_dir="$(list_test_runner_dirs)"
if [ ! -f "$test_runner_dir/teardown-ran" ]; then
    fail "teardown.sh did not run"
fi
if ! grep -q "setup ran in $SUITE_DIR for run " "$test_runner_dir/setup.log"; then
    fail "setup.sh did not run in the suite directory: $(cat "$test_runner_dir/setup.log")"
fi

rm -rf "$RUNS_DIR"/smk-*
run_smk --lanes 1
expect_exit 0
expect_stdout "RUNNING   setup"
expect_stdout "setup ran in"
expect_stdout "RUNNING   teardown"
expect_stdout "teardown ran"
