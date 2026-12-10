#
# Helpers every test in the long suite sources.
#

#
# Prints "Step <n> of $1: $2" for each of $1 steps, sleeping a second after each, so the test
# takes about $1 seconds and its output changes while it runs.
#
run_steps() {
    local step_count="$1"
    local action="$2"
    for step in $(seq 1 "$step_count"); do
        echo "Step $step of $step_count: $action"
        sleep 1
    done
}

#
# Fails the test with a message when SHOW_FAILURE is 1, so a run can show what smk reports for a
# test that did not pass.
#
fail_when_asked() {
    if [ "${SHOW_FAILURE:-}" = "1" ]; then
        echo "Expected the order to be gone after deleting it, but it is still listed."
        exit 1
    fi
}
