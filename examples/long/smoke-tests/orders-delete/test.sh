#!/usr/bin/env bash
#
# Simulates a slow check that the delete action on an order works, taking 8 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 8 "delete an order"
fail_when_asked
