#!/usr/bin/env bash
#
# The two ways smk shows running tests. The lanes view on a terminal redraws a block per lane with
# the last lines of its test's output, and away from a terminal prints those lines under each
# result line. The full view prints every line with its lane and test. `--output`, `--lines` and
# smoke.zon choose between them.
#
source "$(dirname "${BASH_SOURCE[0]}")/../lib/fixture.sh"

add_test alpha <<'SCRIPT'
echo "alpha one"
echo "alpha two"
SCRIPT
add_test beta <<'SCRIPT'
echo "beta one"
echo "beta two"
exit 1
SCRIPT

#
# Away from a terminal, --lines 1 puts only each test's last line under its result line.
#
run_smk --lanes 2 --lines 1
expect_exit 1
expect_stdout "    alpha two"
expect_stdout_lacks "    alpha one"
expect_stdout "    beta two"

#
# The full view with two lanes starts every line with its lane and test.
#
run_smk --lanes 2 --output full
expect_exit 1
expect_stdout " alpha] alpha one"
expect_stdout " beta] beta two"
expect_stdout "RUNNING   alpha (lane "

#
# smoke.zon chooses the view and the line count, and --output beats it.
#
write_config <<'ZON'
.{ .output = .full, .output_lines = 1 }
ZON
run_smk --lanes 2
expect_exit 1
expect_stdout " alpha] alpha one"
run_smk --lanes 1 --output lanes
expect_exit 1
expect_stdout_lacks "RUNNING"
expect_stdout "    alpha two"
expect_stdout_lacks "    alpha one"
printf '.{}\n' > "$SUITE_DIR/smoke.zon"

#
# On a terminal the lanes view draws a status line and a block per busy lane, and moves back over
# them to redraw. `script` gives smk a terminal; its options differ between Linux and macOS.
#
add_test slow <<'SCRIPT'
echo "slow started"
sleep 1
SCRIPT
terminal_file="$SMK_TEST_DIR/terminal.txt"
smk_command="'$SMK_UNDER_TEST' --lanes 3 slow,alpha"
if script --version 2>/dev/null | grep -q util-linux; then
    (cd "$PROJECT_DIR" && TMPDIR="$RUNS_DIR" script -qec "$smk_command" /dev/null) \
        > "$terminal_file" < /dev/null
else
    (cd "$PROJECT_DIR" && TMPDIR="$RUNS_DIR" script -q /dev/null bash -c "$smk_command") \
        > "$terminal_file" < /dev/null
fi
if ! grep -q "smk: " "$terminal_file"; then
    fail "the lanes view drew no status line: $(cat "$terminal_file")"
fi
if ! grep -q "\] .* slow (" "$terminal_file"; then
    fail "the lanes view drew no block for the slow test: $(cat "$terminal_file")"
fi
if ! grep -q "    slow started" "$terminal_file"; then
    fail "the lanes view did not show the slow test's output: $(cat "$terminal_file")"
fi
if ! grep -q "$(printf '\033')\[J" "$terminal_file"; then
    fail "the lanes view never redrew: $(cat "$terminal_file")"
fi
if ! grep -q "Passed 2, failed 0" "$terminal_file"; then
    fail "the run on a terminal did not finish: $(cat "$terminal_file")"
fi
if ! grep -q "$(printf '\033')\[32mPASSED" "$terminal_file"; then
    fail "the run on a terminal wrote PASSED without colour: $(cat "$terminal_file")"
fi

#
# NO_COLOR set to a value turns colour off on a terminal.
#
smk_command="NO_COLOR=1 '$SMK_UNDER_TEST' --lanes 3 alpha"
if script --version 2>/dev/null | grep -q util-linux; then
    (cd "$PROJECT_DIR" && TMPDIR="$RUNS_DIR" script -qec "$smk_command" /dev/null) \
        > "$terminal_file" < /dev/null
else
    (cd "$PROJECT_DIR" && TMPDIR="$RUNS_DIR" script -q /dev/null bash -c "$smk_command") \
        > "$terminal_file" < /dev/null
fi
if ! grep -q "PASSED    alpha" "$terminal_file"; then
    fail "the run with NO_COLOR did not finish: $(cat "$terminal_file")"
fi
if grep -q "$(printf '\033')\[32m" "$terminal_file"; then
    fail "the run with NO_COLOR wrote colour codes: $(cat "$terminal_file")"
fi
