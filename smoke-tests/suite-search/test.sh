#!/usr/bin/env bash
#
# smk finds smoke-tests/smoke.toml from any directory inside the project, --suite picks another
# suite, the rerun command keeps --suite, and with no suite to be found smk says where it looked.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test version <<'SCRIPT'
exit 0
SCRIPT
mkdir -p "$PROJECT_DIR/src/deep" "$PROJECT_DIR/live-tests/live"
: > "$PROJECT_DIR/live-tests/smoke.toml"
echo 'exit 1' > "$PROJECT_DIR/live-tests/live/test.sh"

run_smk_in "$PROJECT_DIR/src/deep" --list
expect_exit 0
expect_stdout "version"

run_smk --suite live-tests
expect_exit 1
expect_stdout "FAILED    live (exit 1, "
expect_stdout "Rerun the failures one at a time with: smk --lanes 1 --suite live-tests live"

run_smk --suite src
expect_exit 2
expect_stderr "smk: There is no smoke.toml in $PROJECT_DIR/src. A suite directory holds a smoke.toml."

#
# The root directory, because every directory inside this repository has smk's own suite above it.
#
run_smk_in / --list
expect_exit 2
expect_stderr "smk: smk found no smoke-tests/smoke.toml in / or any directory above it."
