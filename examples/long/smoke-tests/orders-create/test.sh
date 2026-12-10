#!/usr/bin/env bash
#
# Simulates a slow check that the create action on an order works, taking 7 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 7 "create an order"
