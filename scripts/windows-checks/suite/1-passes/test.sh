#!/usr/bin/env bash
#
# Passes when smk gave the test its directory, its TMPDIR and what setup.sh built.
#
echo "hello from $SMK_TEST_NAME in lane $SMK_LANE"
if [ ! -d "$TMPDIR" ]; then
    echo "TMPDIR is not a directory: $TMPDIR"
    exit 1
fi
if [ ! -f "$SMK_RUN_DIR/ready.txt" ]; then
    echo "setup.sh's file is missing from $SMK_RUN_DIR"
    exit 1
fi
echo data > "$TMPDIR/data.txt"
