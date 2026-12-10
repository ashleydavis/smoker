#!/usr/bin/env bash
#
# Simulates a slow check that the read action on an invoice works, taking 6 seconds.
#
set -euo pipefail
source "$SMK_SUITE_DIR/lib/steps.sh"

run_steps 6 "read an invoice"
