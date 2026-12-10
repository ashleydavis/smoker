# publish-release.sh

Archives one platform's smk build and attaches it to the GitHub release for a version tag. Each platform's release workflow runs it once that platform's tests have passed.

```
scripts/publish-release.sh <tag> <asset name> <binary>
scripts/publish-release.sh v1.2.3 smk-linux-x64 artifacts/smk
```

| Argument | Required | What it does |
| --- | --- | --- |
| `<tag>` | Yes | The version tag being released, such as `v1.2.3`. The tag must already be on GitHub. |
| `<asset name>` | Yes | The archive's name without its extension, such as `smk-linux-x64`. |
| `<binary>` | Yes | The build to publish: `smk`, or `smk.exe` for Windows. |

| Environment variable | Value | Why it is set |
| --- | --- | --- |
| `GH_TOKEN` | A token that may write the repository's releases. A workflow sets it to `github.token`. | The GitHub CLI uses it to make the release and upload to it. |
| `GH_REPO` | The repository, such as `ashleydavis/smoker`. A workflow sets it to `github.repository`. | It names the repository when the script runs outside a clone of it. |

It copies the binary into `tmp/publish-release/<asset name>/`, sets its executable bit and archives it: a `.zip` for a Windows build and a `.tar.gz` for every other. It then makes the tag's release, with install and download notes, unless the release exists already, and attaches the archive, replacing one of the same name. Every platform's workflow runs it for the same tag, possibly at the same moment, so when making the release fails because another run made it first, it carries on to the upload. It prints the name of the archive it attached.
