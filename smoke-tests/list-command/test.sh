#!/usr/bin/env bash
#
# `smk list` prints the selected tests in suite order, a blank line apart, each with the
# description from its test.toml indented under its name; a test without a test.toml is its name
# alone. A test.toml smk cannot read stops it with the test's name, and `smk -- list` runs a test
# called list.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

for name in alpha beta list; do
    add_test "$name" <<'SCRIPT'
exit 0
SCRIPT
done
cat > "$SUITE_DIR/alpha/test.toml" <<'TOML'
description = """
Checks the first thing.
Over two lines.
"""
expected = "Exit code 0."
TOML

run_smk list
expect_exit 0
printf 'alpha\n    Checks the first thing.\n    Over two lines.\n\nbeta\n\nlist\n' > "$SMK_TEST_DIR/all.txt"
if ! diff -u "$SMK_TEST_DIR/all.txt" "$STDOUT_FILE"; then
    fail "smk list did not print every test with its description"
fi

run_smk list beta
expect_exit 0
printf 'beta\n' > "$SMK_TEST_DIR/one.txt"
if ! diff -u "$SMK_TEST_DIR/one.txt" "$STDOUT_FILE"; then
    fail "smk list beta did not print beta alone"
fi

run_smk -- list
expect_exit 0
expect_stdout "PASSED    list ("

printf 'descripton = "Misspelt."\n' > "$SUITE_DIR/beta/test.toml"
run_smk list
expect_exit 2
expect_stderr "smk: beta/test.toml: smk has no setting descripton."
