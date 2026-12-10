#!/usr/bin/env bash
#
# Leaves a process running, which smk finds in the test's job object, kills and fails the test for.
#
( while :; do :; done ) &
echo "started a background loop and exited"
