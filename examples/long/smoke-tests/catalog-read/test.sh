#!/usr/bin/env bash
#
# Simulates a slow check that the read action on a product works, taking 5 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 5 "read a product"
