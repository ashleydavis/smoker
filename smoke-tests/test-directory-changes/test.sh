#!/usr/bin/env bash
#
# A test owns its directory and may leave anything in it. Directories it may not write, such as a
# Go module cache, are still deleted with the test runner directory when every test passes. A failing test
# that deletes its own output.log and leaves a directory smk may not open still gets its report,
# with lines noting the log is gone and the directory could not be read, and the run's summary
# follows.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test leaves-locked-directories <<'SCRIPT'
mkdir -p cache/module/locked
chmod 0000 cache/module/locked
chmod 0555 cache/module cache
SCRIPT

run_smk
expect_exit 0
expect_stdout "PASSED    leaves-locked-directories ("
expect_stdout_lacks "could not delete"
if [ -n "$(list_test_runner_dirs)" ]; then
    fail "smk did not delete the test runner directory"
fi

add_test deletes-its-log <<'SCRIPT'
rm -f "$SMK_TEST_DIR/output.log"
mkdir "$TMPDIR/locked"
chmod 0000 "$TMPDIR/locked"
exit 1
SCRIPT
run_smk
expect_exit 1
expect_stdout "FAILED    deletes-its-log (exit 1, "
expect_stdout "smk could not read this file: FileNotFound."
expect_stdout "    locked/"
expect_stdout "smk could not read everything in the test's directory: AccessDenied."
expect_stdout "Passed 1, failed 1, timed out 0, stopped 0, not run 0."
