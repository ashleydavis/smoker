#!/usr/bin/env bash
#
# Simulates a slow check that the delete action on an account works, taking 5 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 5 "delete an account"
