#!/usr/bin/env bash
#
# Measures how fast smk runs a large suite of quick tests, one lane at a time and in parallel, and
# how much time it adds to each test compared with a plain bash loop. Writes the results to
# docs/performance.md.
#
# See performance.md.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ "$#" -eq 0 ]; then
    echo "Usage: scripts/performance.sh run [suite sizes...]" >&2
    echo "Measures smk on generated suites of quick tests and writes docs/performance.md." >&2
    echo "The default sizes are 100 500 1000." >&2
    exit 2
fi
if [ "$1" != "run" ]; then
    echo "The first argument must be run." >&2
    exit 2
fi
shift

sizes=(100 500 1000)
if [ "$#" -gt 0 ]; then
    sizes=("$@")
fi

#
# Lanes for the parallel runs, and the lane counts the scaling table tries on the largest suite.
#
PARALLEL_LANES=8
SCALING_LANES=(1 2 4 8 16)

#
# Each measurement is taken this many times and the median kept, so one slow run does not decide
# the result.
#
REPEATS=3

WORK_DIR="$REPO_DIR/tmp/performance"
REPORT_FILE="$REPO_DIR/docs/performance.md"
mkdir -p "$WORK_DIR" "$REPO_DIR/docs"

echo "Building smk with ReleaseSafe."
(cd "$REPO_DIR" && zig build -Doptimize=ReleaseSafe --prefix "$WORK_DIR/zig-out")
SMK="$WORK_DIR/zig-out/bin/smk"

#
# Makes a suite of $1 quick tests in $2. Each test writes a few lines of output, makes a file in
# its temporary directory and reads it back, as a fast smoke test checking a command's output
# does, and finishes in a few milliseconds.
#
make_suite() {
    local test_count="$1"
    local suite_dir="$2"
    rm -rf "$suite_dir"
    mkdir -p "$suite_dir"
    printf '.{}\n' > "$suite_dir/smoke.zon"
    local index=1
    while [ "$index" -le "$test_count" ]; do
        local test_dir
        test_dir="$suite_dir/$(printf 'test-%04d' "$index")"
        mkdir -p "$test_dir"
        cat > "$test_dir/test.sh" <<'SCRIPT'
echo "checking the tool's output"
for line in 1 2 3 4 5; do
    echo "line $line"
done
printf 'expected\n' > "$TMPDIR/result.txt"
read -r result < "$TMPDIR/result.txt"
[ "$result" = "expected" ]
echo "done"
SCRIPT
        index=$((index + 1))
    done
}

#
# The baseline: runs every test in suite $1 one after another with a plain bash loop, each in a
# directory of its own under $2 with its output going to a log. The directories are made with one
# command and the loop starts one process a test, bash itself, which is the least any runner must
# do.
#
write_baseline_runner() {
    cat > "$WORK_DIR/baseline.sh" <<'SCRIPT'
#!/usr/bin/env bash
set -eu
suite_dir="$1"
runs_dir="$2"
names=()
directories=()
for test_dir in "$suite_dir"/*/; do
    name="${test_dir%/}"
    name="${name##*/}"
    names+=("$name")
    directories+=("$runs_dir/$name/tmp")
done
mkdir -p "${directories[@]}"
for name in "${names[@]}"; do
    cd "$runs_dir/$name"
    TMPDIR="$runs_dir/$name/tmp" bash "$suite_dir/$name/test.sh" > output.log 2>&1
done
SCRIPT
    chmod +x "$WORK_DIR/baseline.sh"
}

#
# Runs the command given and prints its wall time and the CPU time it and its children used, both
# in seconds. Fails if the command fails.
#
time_command() {
    perl -MTime::HiRes=time -e '
        my $start = time;
        my $status = system(@ARGV);
        my $wall = time - $start;
        my @cpu = times;
        printf "%.3f %.3f\n", $wall, $cpu[2] + $cpu[3];
        exit($status == 0 ? 0 : 1);
    ' -- "$@"
}

#
# Prints the median of the numbers given, one per line on stdin.
#
median() {
    sort -n | awk '{ values[NR] = $1 } END { print values[int((NR + 1) / 2)] }'
}

#
# Measures the command given $REPEATS times and sets WALL and CPU to the medians.
#
measure() {
    local results="$WORK_DIR/results.txt"
    : > "$results"
    local run=1
    while [ "$run" -le "$REPEATS" ]; do
        time_command "$@" >> "$results"
        run=$((run + 1))
    done
    WALL="$(cut -d' ' -f1 "$results" | median)"
    CPU="$(cut -d' ' -f2 "$results" | median)"
}

#
# Writes the script that runs smk on the suite in $1 with the options after it, its output going to
# a file, so smk is timed the same way as the baseline.
#
write_smk_runner() {
    cat > "$WORK_DIR/smk.sh" <<SCRIPT
#!/usr/bin/env bash
set -eu
suite_dir="\$1"
shift
TMPDIR="$WORK_DIR/runs" "$SMK" --suite "\$suite_dir" "\$@" > "$WORK_DIR/smk-output.txt" 2>&1
SCRIPT
    chmod +x "$WORK_DIR/smk.sh"
}

#
# Divides $1 by $2 and prints the result with $3 decimal places.
#
divide() {
    awk -v top="$1" -v bottom="$2" -v places="$3" \
        'BEGIN { printf "%." places "f", top / bottom }'
}

write_baseline_runner
write_smk_runner
mkdir -p "$WORK_DIR/runs"

size_rows=""
scaling_rows=""
largest="${sizes[$((${#sizes[@]} - 1))]}"
for size in "${sizes[@]}"; do
    suite_dir="$WORK_DIR/suite-$size"
    echo "Making a suite of $size tests."
    make_suite "$size" "$suite_dir"

    echo "Timing the plain bash loop on $size tests."
    measure "$WORK_DIR/baseline.sh" "$suite_dir" "$WORK_DIR/baseline-runs"
    baseline_wall="$WALL"
    baseline_cpu="$CPU"

    echo "Timing smk --lanes 1 on $size tests."
    measure "$WORK_DIR/smk.sh" "$suite_dir" --lanes 1 --output lanes
    sequential_wall="$WALL"
    sequential_cpu="$CPU"

    echo "Timing smk --lanes $PARALLEL_LANES on $size tests."
    measure "$WORK_DIR/smk.sh" "$suite_dir" --lanes "$PARALLEL_LANES"
    parallel_wall="$WALL"

    echo "Timing smk --lanes $PARALLEL_LANES --output full on $size tests."
    measure "$WORK_DIR/smk.sh" "$suite_dir" --lanes "$PARALLEL_LANES" --output full
    full_wall="$WALL"

    overhead_ms="$(divide "$(awk -v a="$sequential_wall" -v b="$baseline_wall" \
        'BEGIN { print (a - b) * 1000 }')" "$size" 2)"
    cpu_ms="$(divide "$(awk -v a="$sequential_cpu" -v b="$baseline_cpu" \
        'BEGIN { print (a - b) * 1000 }')" "$size" 2)"
    speedup="$(divide "$sequential_wall" "$parallel_wall" 1)"
    rate="$(divide "$size" "$parallel_wall" 0)"
    size_rows+="| $size | ${baseline_wall}s | ${sequential_wall}s | ${parallel_wall}s"
    size_rows+=" | ${full_wall}s | ${speedup}x | $rate | $overhead_ms ms | $cpu_ms ms |"$'\n'

    if [ "$size" = "$largest" ]; then
        for lanes in "${SCALING_LANES[@]}"; do
            echo "Timing smk --lanes $lanes on $size tests."
            measure "$WORK_DIR/smk.sh" "$suite_dir" --lanes "$lanes" --output lanes
            lane_speedup="$(divide "$sequential_wall" "$WALL" 1)"
            lane_rate="$(divide "$size" "$WALL" 0)"
            scaling_rows+="| $lanes | ${WALL}s | ${lane_speedup}x | $lane_rate |"$'\n'
        done
    fi
done

cpu_model="$(awk -F': ' '/model name/ { print $2; exit }' /proc/cpuinfo 2>/dev/null || true)"
if [ -z "$cpu_model" ]; then
    cpu_model="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo "unknown")"
fi
cpu_count="$(getconf _NPROCESSORS_ONLN)"
process_count="$(ps -e | wc -l | tr -d ' ')"

cat > "$REPORT_FILE" <<REPORT
# smk performance

How fast \`smk\`, smoker's command for running a project's smoke tests, runs a large suite of quick tests, and how much time smk itself adds to each test. \`scripts/performance.sh run\` measured these numbers and wrote this file; run it again to measure your own machine.

## The suites

Each suite is made of quick tests generated by the script. A test writes a few lines of output, makes a file in its temporary directory, reads it back and checks it, which takes bash a few milliseconds. The tests do no waiting, so the times below are what running a test costs, and none of it is a test's own work.

The baseline is a plain bash loop that runs each test one after another, in a directory of its own with its output going to a log. The loop makes every directory with one command and starts one process a test, bash itself, which is the least any runner must do. smk does more for each test: a process group, a test runner directory, copying the output to the log and the view, looking for processes the test left running, and the report.

Every number is the median of $REPEATS runs. smk's output goes to a file, so the lanes view prints each test's last lines under its result line.

## The machine

| | |
| --- | --- |
| CPU | $cpu_model |
| Cores | $cpu_count |
| System | $(uname -sr) |
| Processes running | $process_count |
| smk | $("$SMK" --version) (ReleaseSafe) |
| Measured | $(date '+%Y-%m-%d %H:%M %Z') |

## Sequential and parallel

| Tests | Bash loop | smk, 1 lane | smk, $PARALLEL_LANES lanes | smk, $PARALLEL_LANES lanes, full view | Speedup | Tests a second | Time smk adds a test | smk's CPU a test |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
$size_rows
- Speedup is the one-lane time divided by the $PARALLEL_LANES-lane time.
- Tests a second is for $PARALLEL_LANES lanes.
- Time smk adds a test is the one-lane time less the bash loop's time, divided by the number of tests.
- smk's CPU a test is the CPU time of the one-lane run, smk and its tests together, less the bash loop's, divided by the number of tests.

## Lanes

The suite of $largest tests with different lane counts.

| Lanes | Time | Speedup over 1 lane | Tests a second |
| --- | --- | --- | --- |
$scaling_rows
REPORT

rm -rf "$WORK_DIR"
echo "Wrote $REPORT_FILE"
