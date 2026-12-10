# Working on smoker

smoker is written in Zig. Zig and what-changed are locked in `mise.toml`; run `mise install` first. [src/README.md](../src/README.md) describes how the source is laid out, and [How smoker works](how-it-works.md) explains what smk does during a run.

## Building and testing

- `zig build` builds `zig-out/bin/smk`.
- `zig build test` runs the unit tests.
- `zig build compile` compiles smk and its unit tests for Linux, macOS and Windows without running them, so a change that breaks another platform fails on your machine.
- `scripts/smoke-tests.sh all` builds smk and runs smk's own smoke tests in `smoke-tests/` with it. Each makes a small suite and runs the smk under test on it. They need `perl`, `ps` and `script` on the PATH; `script` comes with util-linux on Linux and with macOS.
- `scripts/coverage.sh run` runs both under [kcov](https://github.com/SimonKagstrom/kcov) and fails unless every line of smk's code ran. The report is in `tmp/coverage/merged/kcov-merged/index.html`. It needs kcov, which runs on Linux.
- `scripts/test-everything.sh run` runs every check whose files changed since it last passed, as [what-changed](https://github.com/ashleydavis/what-changed) reports them.
- `scripts/performance.sh run` measures smk on generated suites of quick tests and writes `docs/performance.md`.
- `scripts/windows-checks.sh wine` builds smk for Windows and, under Wine in Docker, runs its unit tests and checks smk's results on two small suites. On Windows, `scripts/windows-checks.sh native` runs the same checks in Git Bash.
- `scripts/install-hooks.sh install` links the pre-commit hook, which runs `scripts/test-everything.sh run` before each commit, so a commit that changes the source compiles it for every platform with `zig build compile` and runs the tests first. Run it once in each clone.

Each script has a `.md` beside it describing its arguments.

## CI

Each workflow has its own file in `.github/workflows/`:

| Workflow | Runs on | What it does |
| --- | --- | --- |
| `ci.yml` | Every push, pull requests to main | The quick check: the unit tests and smoke tests on Linux, side by side. |
| `test-<platform>.yml` | Every push | The unit tests and smk's own checks on one platform: the smoke tests on Linux and macOS, `scripts/windows-checks.sh native` on Windows. `test-linux-x64.yml` also checks coverage. |
| `release-<platform>.yml` | A `v*.*.*` tag | Builds smk for one platform, tests that build on the platform, then attaches it to the tag's GitHub release with `scripts/publish-release.sh`. |

The platforms are `linux-x64`, `linux-arm64`, `macos-x64`, `macos-arm64`, `windows-x64` and `windows-arm64`. A push only tests: nothing is released until a tag is pushed.

## Releasing

Push a version tag:

```
git tag v1.2.3
git push origin v1.2.3
```

The tag starts every platform's release workflow. The first to pass makes the `v1.2.3` release, and the others add their builds to it, so one release holds every platform's build and a project's `"github:ashleydavis/smoker" = "1.2.3"` finds each under that one version. A platform whose tests fail adds no build, and its workflow run shows the failure.
