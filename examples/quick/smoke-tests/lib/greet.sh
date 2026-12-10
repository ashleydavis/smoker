#
# Helpers every greet smoke test sources.
#

#
# Runs the greet program that setup.sh built.
#
greet() {
    "$SMK_RUN_DIR/bin/greet" "$@"
}

#
# Fails the test unless the text in $1 is exactly the text in $2.
#
expect_equal() {
    if [ "$1" != "$2" ]; then
        echo "Expected:"
        echo "$2"
        echo "Got:"
        echo "$1"
        exit 1
    fi
}
