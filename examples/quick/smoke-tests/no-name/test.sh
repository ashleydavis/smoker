#!/usr/bin/env bash
#
# greet with no name prints its usage and exits 2.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/greet.sh"

exit_code=0
output="$(greet 2>&1)" || exit_code=$?
echo "$output"
expect_equal "$exit_code" "2"
expect_equal "$output" "Usage: greet <name>"
