#!/usr/bin/env bash
#
# Simulates a slow check that the create action on an account works, taking 4 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 4 "create an account"
