#!/usr/bin/env bash
#
# Archives one platform's smk build and attaches it to the GitHub release for a version tag,
# making the release first when no other platform has. Each platform's release workflow runs it.
#
# See publish-release.md.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

usage() {
    echo "Usage: scripts/publish-release.sh <tag> <asset name> <binary>" >&2
    echo "Example: scripts/publish-release.sh v1.2.3 smk-linux-x64 zig-out/bin/smk" >&2
}

if [ "$#" -ne 3 ]; then
    usage
    exit 2
fi

TAG="$1"
ASSET="$2"
BINARY="$3"

if [ -z "${GH_TOKEN:-}" ]; then
    echo "GH_TOKEN is not set. A workflow sets it to github.token; locally, run" >&2
    echo "export GH_TOKEN=<token> with a token that may write releases, then run this again." >&2
    exit 2
fi
if [[ ! "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "$TAG is not a version tag such as v1.2.3." >&2
    exit 2
fi
if [ ! -f "$BINARY" ]; then
    echo "There is no build at $BINARY." >&2
    exit 1
fi

WORK_DIR="$REPO_DIR/tmp/publish-release/$ASSET"
rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR"

#
# The archive holds the binary alone, with the executable bit set again, because it does not
# survive an upload-artifact round trip and every download would arrive unrunnable.
#
binary_name="$(basename "$BINARY")"
cp "$BINARY" "$WORK_DIR/$binary_name"
chmod +x "$WORK_DIR/$binary_name"
case "$binary_name" in
    *.exe)
        archive="$WORK_DIR/$ASSET.zip"
        (cd "$WORK_DIR" && zip -q "$archive" "$binary_name")
        ;;
    *)
        archive="$WORK_DIR/$ASSET.tar.gz"
        tar -czf "$archive" -C "$WORK_DIR" "$binary_name"
        ;;
esac

#
# Every platform's workflow runs this script for the same tag, in any order and possibly at the
# same moment. The first makes the release. A create that fails because another platform's run
# made the release a moment earlier carries on to the upload, and any other failure stops here.
#
if ! gh release view "$TAG" > /dev/null 2>&1; then
    notes_file="$WORK_DIR/notes.md"
    cat > "$notes_file" <<EOF
smk ${TAG#v}.

## Install with mise

\`\`\`toml
[tools]
"github:ashleydavis/smoker" = "${TAG#v}"
\`\`\`

## Download

- **Linux x64**: \`smk-linux-x64.tar.gz\`
- **Linux arm64**: \`smk-linux-arm64.tar.gz\`
- **macOS x64**: \`smk-macos-x64.tar.gz\`
- **macOS arm64**: \`smk-macos-arm64.tar.gz\`
- **Windows x64**: \`smk-windows-x64.zip\`
- **Windows arm64**: \`smk-windows-arm64.zip\`

Each platform's build is added as its release workflow finishes. Extract the archive and put \`smk\` (\`smk.exe\` on Windows) on the PATH. It needs \`bash\` on the PATH to run tests: on Windows, the one Git for Windows installs.
EOF
    if ! gh release create "$TAG" --verify-tag --title "smk $TAG" --notes-file "$notes_file"; then
        gh release view "$TAG" > /dev/null
        echo "Another platform made the $TAG release first."
    fi
fi

gh release upload "$TAG" "$archive" --clobber
echo "Attached $(basename "$archive") to the $TAG release."
