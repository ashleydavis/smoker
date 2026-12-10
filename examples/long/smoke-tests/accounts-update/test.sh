#!/usr/bin/env bash
#
# Simulates a slow check that the update action on an account works, taking 8 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 8 "update an account"
