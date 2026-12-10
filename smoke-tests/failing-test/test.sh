#!/usr/bin/env bash
#
# A test that exits non-zero fails: smk prints its exit code, then at the end its working directory,
# what its temporary directory holds and every log it wrote, the lists of results, the rerun
# command and exit code 1, and keeps the failed test's directory while deleting the passed one's.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test good <<'SCRIPT'
echo "good ran"
SCRIPT
add_test bad <<'SCRIPT'
echo "bad is about to fail"
mkdir "$TMPDIR/cache"
printf '{}' > "$TMPDIR/cache/data.json"
echo "server stopped early" > "$TMPDIR/server.log"
printf 'no newline at the end'
exit 3
SCRIPT
add_test silent <<'SCRIPT'
exit 4
SCRIPT

run_smk
expect_exit 1
expect_stdout "PASSED    good ("
expect_stdout "FAILED    bad (exit 3, "
expect_stdout "FAILED    silent (exit 4, "
expect_stdout "bad is about to fail"
expect_stdout "no newline at the end"
expect_stdout "(empty)"
expect_stdout "===== FAILED    bad (exit 3, "
expect_stdout "Working directory: $(list_test_runner_dirs)/tests/bad"
expect_stdout "Temporary directory: $(list_test_runner_dirs)/tests/bad/tmp"
expect_stdout "    cache/"
expect_stdout "    cache/data.json (2 bytes)"
expect_stdout "    server.log (21 bytes)"
expect_stdout "----- $(list_test_runner_dirs)/tests/bad/output.log"
expect_stdout "----- $(list_test_runner_dirs)/tests/bad/tmp/server.log"
expect_stdout "server stopped early"
expect_stdout "Passed (1):"
expect_stdout "Did not pass (2):"
expect_stdout "Passed 1, failed 2, timed out 0, stopped 0, not run 0."
expect_stdout "Rerun the failures one at a time with: smk --lanes 1 bad,silent"
expect_stdout "The failed tests' files are in "

test_runner_dir="$(list_test_runner_dirs)"
if [ ! -f "$test_runner_dir/tests/bad/output.log" ]; then
    fail "the failed test's log was deleted"
fi
if [ -d "$test_runner_dir/tests/good" ]; then
    fail "the passed test's directory was kept"
fi
