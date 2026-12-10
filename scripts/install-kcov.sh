#!/usr/bin/env bash
#
# Builds kcov from its source release and installs it, for scripts/coverage.sh on an Ubuntu CI
# runner. Ubuntu has no kcov package, so kcov is built from the release coverage.sh was written
# against.
#
# See install-kcov.md.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

#
# The kcov release coverage.sh was written against.
#
KCOV_VERSION="43"

if [ "$#" -ne 1 ] || [ "$1" != "install" ]; then
    echo "Usage: scripts/install-kcov.sh install" >&2
    echo "Builds kcov $KCOV_VERSION from source and installs it with sudo, on Ubuntu." >&2
    exit 2
fi

BUILD_DIR="$REPO_DIR/tmp/kcov-build"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

sudo apt-get update
sudo apt-get install -y cmake binutils-dev libdw-dev libcurl4-openssl-dev zlib1g-dev \
    libiberty-dev libssl-dev
curl -fsSL "https://github.com/SimonKagstrom/kcov/archive/refs/tags/v$KCOV_VERSION.tar.gz" |
    tar xz -C "$BUILD_DIR"
SOURCE_DIR="$BUILD_DIR/kcov-$KCOV_VERSION"
cmake -S "$SOURCE_DIR" -B "$SOURCE_DIR/build" -DCMAKE_BUILD_TYPE=Release
cmake --build "$SOURCE_DIR/build" -j "$(nproc)"
sudo cmake --install "$SOURCE_DIR/build"
echo "Installed $(command -v kcov)."
