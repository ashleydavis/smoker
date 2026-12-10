#!/usr/bin/env bash
#
# greet greets the name it is given.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/greet.sh"

output="$(greet Sam)"
echo "$output"
expect_equal "$output" "Hello, Sam!"
