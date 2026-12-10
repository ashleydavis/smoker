#!/usr/bin/env bash
#
# A test whose PATH holds no bash, or holds a bash that cannot run, fails without starting, with
# the reason in its report, and the other tests still run. A bash smk may not run is passed over
# for the next one on the PATH, as a shell does.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test version <<'SCRIPT'
exit 0
SCRIPT

printf '.{ .env = .{ .{ .name = "PATH", .value = "%s" } } }\n' "$SMK_TEST_DIR/empty-bin" \
    > "$SUITE_DIR/smoke.zon"
mkdir -p "$SMK_TEST_DIR/empty-bin"
run_smk
expect_exit 1
expect_stdout "FAILED    version (could not start, "
expect_stdout "smk found no bash in the PATH this job runs with, so it could not start it."

mkdir -p "$SMK_TEST_DIR/locked-bin"
echo "not a program" > "$SMK_TEST_DIR/locked-bin/bash"
chmod 0644 "$SMK_TEST_DIR/locked-bin/bash"
printf '.{ .env = .{ .{ .name = "PATH", .value = "%s:%s" } } }\n' "$SMK_TEST_DIR/locked-bin" \
    "$(dirname "$(command -v bash)")" > "$SUITE_DIR/smoke.zon"
run_smk
expect_exit 0
expect_stdout "PASSED    version ("

mkdir -p "$SMK_TEST_DIR/broken-bin"
echo "not a program" > "$SMK_TEST_DIR/broken-bin/bash"
chmod 0755 "$SMK_TEST_DIR/broken-bin/bash"
printf '.{ .env = .{ .{ .name = "PATH", .value = "%s" } } }\n' "$SMK_TEST_DIR/broken-bin" \
    > "$SUITE_DIR/smoke.zon"
run_smk
expect_exit 1
expect_stdout "FAILED    version (could not start, "
expect_stdout "smk could not start bash for this job: "
