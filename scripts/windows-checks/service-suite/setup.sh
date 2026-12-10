#!/usr/bin/env bash
#
# Starts a loop in the background, as a setup.sh starts a service, and the suite has no
# teardown.sh to stop it, so the sweep at the end of the run finds it and fails the run.
#
echo "service starting"
( while :; do :; done ) &
