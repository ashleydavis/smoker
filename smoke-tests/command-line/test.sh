#!/usr/bin/env bash
#
# --help and --version print and exit 0 without a suite; a mistake on the command line exits 2
# with a sentence naming it.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

run_smk_in "$SMK_TEST_DIR" --help
expect_exit 0
expect_stdout "Usage: smk [options] [selection...]"
expect_stdout "--lanes N"

run_smk_in "$SMK_TEST_DIR" -h
expect_exit 0
expect_stdout "Usage: smk"

run_smk_in "$SMK_TEST_DIR" --version
expect_exit 0
expect_stdout "smk "

run_smk --lanes 0
expect_exit 2
expect_stderr "smk: The option --lanes needs a whole number from 1 to 256, not \"0\"."
expect_stderr "Run smk --help for the options."

run_smk --frobnicate
expect_exit 2
expect_stderr "smk: There is no option --frobnicate."
