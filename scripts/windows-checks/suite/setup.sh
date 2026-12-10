#!/usr/bin/env bash
#
# Leaves a file in the test runner directory for 1-passes to find. Only bash's own commands are used, as
# Git Bash under Wine cannot start other programs.
#
echo "setup ran"
echo ready > "$SMK_RUN_DIR/ready.txt"
