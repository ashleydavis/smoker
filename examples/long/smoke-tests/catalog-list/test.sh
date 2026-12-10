#!/usr/bin/env bash
#
# Simulates a slow check that the list action on a product works, taking 4 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 4 "list a product"
