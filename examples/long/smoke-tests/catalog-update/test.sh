#!/usr/bin/env bash
#
# Simulates a slow check that the update action on a product works, taking 6 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 6 "update a product"
