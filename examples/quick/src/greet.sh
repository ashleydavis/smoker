#!/usr/bin/env bash
#
# greet: prints a greeting for the name it is given. The build replaces @VERSION@ with the
# version in the VERSION file.
#
set -euo pipefail

version="@VERSION@"

case "${1:-}" in
    --version)
        echo "greet $version"
        ;;
    "")
        echo "Usage: greet <name>" >&2
        exit 2
        ;;
    *)
        echo "Hello, $1!"
        ;;
esac
