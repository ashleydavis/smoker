#!/usr/bin/env bash
#
# Links the repository's checked-in pre-commit hook into the clone's own hooks directory, which git
# does not keep under version control, so every clone runs scripts/test-everything.sh before each
# commit. It links the file rather than setting core.hooksPath, so git's configuration is
# unchanged.
#
# See install-hooks.md.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ "$#" -ne 1 ] || [ "$1" != "install" ]; then
    echo "Usage: scripts/install-hooks.sh install" >&2
    echo "Links .githooks/pre-commit into this clone's hooks directory." >&2
    exit 2
fi

hooks_dir="$(git -C "$REPO_DIR" rev-parse --path-format=absolute --git-common-dir)/hooks"
mkdir -p "$hooks_dir"
ln -sfn "$REPO_DIR/.githooks/pre-commit" "$hooks_dir/pre-commit"
echo "Installed: $hooks_dir/pre-commit -> $REPO_DIR/.githooks/pre-commit"
echo "Every commit now runs scripts/test-everything.sh run. Skip it once with git commit --no-verify."
