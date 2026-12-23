#!/usr/bin/env bash
#
# Leaves a file in the test runner directory for 1-passes to find.
#
echo "setup ran"
echo ready > "$SMK_RUN_DIR/ready.txt"
