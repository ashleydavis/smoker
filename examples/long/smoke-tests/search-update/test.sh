#!/usr/bin/env bash
#
# Simulates a slow check that the update action on a saved search works, taking 4 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 4 "update a saved search"
