#!/usr/bin/env bash
#
# Simulates a slow check that the read action on a saved search works, taking 9 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 9 "read a saved search"
