#!/usr/bin/env bash
#
# A failure smk cannot carry on from, such as a test runner directory it cannot make, stops smk with exit
# code 1 and a sentence naming the error and what smk was doing.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test version <<'SCRIPT'
exit 0
SCRIPT

mkdir -p "$SMK_TEST_DIR/read-only"
chmod 0555 "$SMK_TEST_DIR/read-only"
run_smk_with_env TMPDIR="$SMK_TEST_DIR/read-only" --
chmod 0755 "$SMK_TEST_DIR/read-only"
expect_exit 1
expect_stderr "smk stopped: AccessDenied while making the test runner directory."
