#!/usr/bin/env bash
#
# Every mistake in smoke.toml, in the suite or in SMK_LANES stops smk with exit code 2 and a
# sentence naming it, before any test starts.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test version <<'SCRIPT'
exit 0
SCRIPT

#
# Writes the smoke.toml text $1, runs smk and checks it refused with the message $2.
#
expect_config_refused() {
    printf '%s\n' "$1" > "$SUITE_DIR/smoke.toml"
    run_smk
    expect_exit 2
    expect_stderr "$2"
    expect_stdout_lacks "PASSED"
}

expect_config_refused 'lanes =' "smk: smoke.toml is not valid TOML at line 1, column "
expect_config_refused 'colour = 1' "smk: smoke.toml: smk has no setting colour."
expect_config_refused 'lanes = "five"' "smk: smoke.toml: lanes must be a whole number, not text."
expect_config_refused 'lanes = -1' "smk: smoke.toml: lanes is -1; it must be from 0 to 4294967295."
expect_config_refused 'lanes = 0' "smk: smoke.toml sets lanes to 0; it must be from 1 to 256."
expect_config_refused $'[[test_timeouts]]\nname = "gone"\nseconds = 5' \
    "smk: smoke.toml sets a timeout for the test gone, which the suite does not have."
expect_config_refused $'[[env]]\nname = "SMK_LANE"\nvalue = "9"' \
    "smk: smoke.toml sets SMK_LANE in env, which smk sets for every test itself."

: > "$SUITE_DIR/smoke.toml"
run_smk_with_env SMK_LANES=many --
expect_exit 2
expect_stderr "smk: SMK_LANES is \"many\"; it must be a whole number from 1 to 256."

mkdir -p "$SUITE_DIR/bad name"
echo 'exit 0' > "$SUITE_DIR/bad name/test.sh"
run_smk
expect_exit 2
expect_stderr "smk: The test directory \"bad name\" in $SUITE_DIR has a character smk cannot select."
rm -rf "$SUITE_DIR/bad name" "$SUITE_DIR/version"

run_smk
expect_exit 2
expect_stderr "smk: The suite $SUITE_DIR has no tests. A test is a directory in it that holds a test.sh."
