#!/usr/bin/env bash
#
# Simulates a slow check that the list action on a saved search works, taking 8 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 8 "list a saved search"
