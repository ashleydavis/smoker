#!/usr/bin/env bash
#
# Helpers every smk smoke test sources. Each test builds a small project with its own suite inside
# its test directory, runs the smk under test on it and checks what smk printed and did.
#
# The smk under test is $SMK_UNDER_TEST, set by scripts/smoke-tests.sh, so the same tests run the
# plain build and, through scripts/kcov-smk.sh, the coverage build.
#

if [ -z "${SMK_TEST_DIR:-}" ]; then
    echo "This is one of smk's smoke tests. Run it with: scripts/smoke-tests.sh <test name>" >&2
    exit 2
fi
if [ -z "${SMK_UNDER_TEST:-}" ]; then
    echo "SMK_UNDER_TEST is not set. Run the suite with: scripts/smoke-tests.sh all" >&2
    exit 2
fi

set -euo pipefail

#
# The project the test builds and runs the smk under test in.
#
PROJECT_DIR="$SMK_TEST_DIR/project"

#
# The project's suite directory.
#
SUITE_DIR="$PROJECT_DIR/smoke-tests"

#
# Where the smk under test makes its test runner directories, so they stay inside this test's directory.
#
RUNS_DIR="$SMK_TEST_DIR/runs"

#
# What the last run_smk printed on stdout and stderr.
#
STDOUT_FILE="$SMK_TEST_DIR/stdout.txt"
STDERR_FILE="$SMK_TEST_DIR/stderr.txt"

mkdir -p "$SUITE_DIR" "$RUNS_DIR"
printf '.{}\n' > "$SUITE_DIR/smoke.zon"

#
# Prints why the test failed, then what the last run of smk printed, and exits 1.
#
fail() {
    echo "FAIL: $*" >&2
    echo "--- stdout of the last smk run:" >&2
    cat "$STDOUT_FILE" >&2 || true
    echo "--- stderr of the last smk run:" >&2
    cat "$STDERR_FILE" >&2 || true
    exit 1
}

#
# Replaces the suite's smoke.zon with the text on stdin.
#
write_config() {
    cat > "$SUITE_DIR/smoke.zon"
}

#
# Adds a test called $1 to the suite, with the script on stdin as its test.sh.
#
add_test() {
    mkdir -p "$SUITE_DIR/$1"
    cat > "$SUITE_DIR/$1/test.sh"
}

#
# Adds setup.sh or teardown.sh ($1 is setup or teardown) to the suite, with the script on stdin.
#
add_suite_script() {
    cat > "$SUITE_DIR/$1.sh"
}

#
# Runs the smk under test in the project with the arguments given, recording its output and
# setting SMK_EXIT to its exit code. Extra variables can be set for it with `env` in front:
# run_smk_with_env VAR=value -- args.
#
run_smk() {
    run_smk_in "$PROJECT_DIR" "$@"
}

#
# Runs the smk under test in directory $1 with the remaining arguments.
#
run_smk_in() {
    local directory="$1"
    shift
    set +e
    (cd "$directory" && TMPDIR="$RUNS_DIR" "$SMK_UNDER_TEST" "$@") \
        > "$STDOUT_FILE" 2> "$STDERR_FILE" < /dev/null
    SMK_EXIT=$?
    set -e
}

#
# Runs the smk under test in the project with extra environment variables. Arguments before `--`
# are VAR=value pairs, the rest go to smk. The array is expanded with `+` so an empty one works
# under `set -u` in the bash 3.2 macOS ships.
#
run_smk_with_env() {
    local variables=()
    while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
        variables+=("$1")
        shift
    done
    shift
    set +e
    (cd "$PROJECT_DIR" && env TMPDIR="$RUNS_DIR" ${variables[@]+"${variables[@]}"} "$SMK_UNDER_TEST" "$@") \
        > "$STDOUT_FILE" 2> "$STDERR_FILE" < /dev/null
    SMK_EXIT=$?
    set -e
}

#
# Fails unless the last smk run exited with code $1.
#
expect_exit() {
    if [ "$SMK_EXIT" -ne "$1" ]; then
        fail "smk exited $SMK_EXIT, expected $1"
    fi
}

#
# Fails unless the last smk run printed the text $1 on stdout.
#
expect_stdout() {
    if ! grep -qF -- "$1" "$STDOUT_FILE"; then
        fail "stdout does not contain: $1"
    fi
}

#
# Fails if the last smk run printed the text $1 on stdout.
#
expect_stdout_lacks() {
    if grep -qF -- "$1" "$STDOUT_FILE"; then
        fail "stdout contains: $1"
    fi
}

#
# Fails unless the last smk run printed the text $1 on stderr.
#
expect_stderr() {
    if ! grep -qF -- "$1" "$STDERR_FILE"; then
        fail "stderr does not contain: $1"
    fi
}

#
# Prints the test runner directories the smk under test has left, one per line.
#
list_test_runner_dirs() {
    find "$RUNS_DIR" -mindepth 1 -maxdepth 1 -name 'smk-*' -type d
}

#
# Runs the command $@ in place of the shell, with SIGINT and SIGQUIT back to their defaults. bash
# starts a background job with both ignored, and smk leaves a signal it was started with ignored
# as it is, so a test that interrupts a background smk starts it with this.
#
exec_with_default_signals() {
    exec perl -e '$SIG{INT} = "DEFAULT"; $SIG{QUIT} = "DEFAULT"; exec { $ARGV[0] } @ARGV; die "could not run $ARGV[0]: $!\n"' "$@"
}

#
# Prints the pid of the smk process started as $1. That is $1 itself, unless $1 is the kcov the
# coverage build runs under, in which case it is kcov's child called smk. On Linux that smk has a
# child called smk too, the process it runs the suite in, which is passed over.
#
smk_pid_of() {
    local launched_pid="$1"
    if [ "$(basename "$(ps -o comm= -p "$launched_pid")")" = "smk" ]; then
        echo "$launched_pid"
    else
        pgrep -P "$launched_pid" -x smk
    fi
}

#
# Fails the test unless the process $1 ends within 2 seconds. A process smk killed is gone only
# once its new parent, the system's init, has reaped it, which takes a moment.
#
expect_process_ended() {
    local waited=0
    while kill -0 "$1" 2> /dev/null; do
        if [ "$waited" -ge 20 ]; then
            kill -KILL "$1" 2> /dev/null || true
            fail "the process $1 was still running 2 seconds after smk ended"
        fi
        sleep 0.1
        waited=$(( waited + 1 ))
    done
}

#
# Waits up to $2 seconds for a file matching the glob $1 to exist, failing the test if none does.
# The glob is matched again on every check, so it can name a test runner directory not made yet.
#
wait_for_file() {
    local waited=0
    while ! compgen -G "$1" > /dev/null; do
        if [ "$waited" -ge "$(( $2 * 10 ))" ]; then
            fail "$1 did not appear within $2 seconds"
        fi
        sleep 0.1
        waited=$(( waited + 1 ))
    done
}
