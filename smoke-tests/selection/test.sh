#!/usr/bin/env bash
#
# Names, comma-separated lists, globs and numbers select tests, in suite order; a pattern that
# matches nothing stops the run before it starts; --list prints the selection; `--` lets a
# selection start with a hyphen.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

for name in 1-reply 2-short 10-pickers create-config create-component version; do
    add_test "$name" <<'SCRIPT'
exit 0
SCRIPT
done
mkdir -p "$SUITE_DIR/fixtures-only" "$SUITE_DIR/lib"
echo 'exit 1' > "$SUITE_DIR/lib/test.sh"
touch "$SUITE_DIR/notes.txt"

run_smk --list
expect_exit 0
printf '1-reply\n2-short\n10-pickers\ncreate-component\ncreate-config\nversion\n' > "$SMK_TEST_DIR/all.txt"
if ! diff -u "$SMK_TEST_DIR/all.txt" "$STDOUT_FILE"; then
    fail "--list did not print every test in suite order"
fi

run_smk --list version,'create-*' 1
expect_exit 0
printf '1-reply\ncreate-component\ncreate-config\nversion\n' > "$SMK_TEST_DIR/some.txt"
if ! diff -u "$SMK_TEST_DIR/some.txt" "$STDOUT_FILE"; then
    fail "the selection was wrong"
fi

run_smk version
expect_exit 0
expect_stdout "PASSED    version ("
expect_stdout "Passed 1, failed 0"

run_smk version,nothing-like-this
expect_exit 2
expect_stderr "smk: No test matches \"nothing-like-this\". Run smk --list to see the suite's tests."

run_smk --list -- -odd
expect_exit 2
expect_stderr "No test matches \"-odd\""
