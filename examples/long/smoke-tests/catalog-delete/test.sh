#!/usr/bin/env bash
#
# Simulates a slow check that the delete action on a product works, taking 9 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 9 "delete a product"
