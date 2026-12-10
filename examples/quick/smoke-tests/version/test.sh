#!/usr/bin/env bash
#
# greet --version prints the version the build stamped in from the VERSION file.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/greet.sh"

output="$(greet --version)"
echo "$output"
expect_equal "$output" "greet $(cat "$SMK_SUITE_DIR/../VERSION")"
