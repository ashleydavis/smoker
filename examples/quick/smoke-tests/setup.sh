#!/usr/bin/env bash
#
# Builds the greet program once for the whole run, into SMK_RUN_DIR, where every test runs it
# from. The build stamps the version from the VERSION file into the program, as a real build
# step would.
#
set -euo pipefail

project_dir="$SMK_SUITE_DIR/.."
version="$(cat "$project_dir/VERSION")"
mkdir -p "$SMK_RUN_DIR/bin"
sed "s/@VERSION@/$version/" "$project_dir/src/greet.sh" > "$SMK_RUN_DIR/bin/greet"
chmod +x "$SMK_RUN_DIR/bin/greet"
echo "Built greet $version into $SMK_RUN_DIR/bin."
