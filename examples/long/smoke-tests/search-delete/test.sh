#!/usr/bin/env bash
#
# Simulates a slow check that the delete action on a saved search works, taking 7 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 7 "delete a saved search"
