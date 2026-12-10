#!/usr/bin/env bash
#
# Simulates a slow check that the create action on a saved search works, taking 6 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 6 "create a saved search"
