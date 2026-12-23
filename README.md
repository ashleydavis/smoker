# smoker

smoker runs a project's smoke tests. Each smoke test is a bash script in a directory of its own. The `smk` command finds the tests, runs the ones you pick side by side in lanes and reports what passed and what failed.

## Install

Add smk to the project's `mise.toml`, locked to a release, then run `mise install`:

```toml
[tools]
"github:ashleydavis/smoker" = "1.0.0"
```

Or download the archive for your platform from the [releases](https://github.com/ashleydavis/smoker/releases), extract `smk` (`smk.exe` on Windows) and put it on the PATH. smk runs on Linux and macOS, x64 and arm64, and on Windows x64. It needs `bash` on the PATH. On Windows, run smk from Git Bash, as [On Windows](docs/reference.md#on-windows) explains.

## Quickstart

A suite is a directory holding a `smoke.zon`, and a test is a directory in the suite holding a `test.sh`:

```
mkdir -p smoke-tests/version
printf '.{}\n' > smoke-tests/smoke.zon
```

`smoke-tests/version/test.sh` runs the project's program and fails if it fails. Replace `mytool` with your program:

```bash
#!/usr/bin/env bash
set -euo pipefail
mytool --version
```

A test passes when `test.sh` exits 0. Run the tests from anywhere in the project:

| Command | What it does |
| --- | --- |
| `smk` | Runs every test, several at once. |
| `smk version` | Runs one test. |
| `smk --lanes 1 version` | Runs one test at a time and shows every line of its output, for debugging. |
| `smk --repeat 2 version` | Runs two copies of a test at once, to check it can run beside others. |

smk exits 0 when every test passed and 1 when any did not. After a failure it prints the test's output and logs, and keeps its directory to look at.

Two example projects show smk at work. [examples/quick](examples/quick/README.md) is a small program with a suite that builds it once in `setup.sh` and shares helpers in `lib/`. [examples/long](examples/long/README.md) runs 25 slow tests in 5 lanes, so you can watch the lanes view. Run `smk` in either directory to see a run.

## Guides

- [Adding smoker to a project](docs/user-guide.md) takes a project from no smoke tests to a suite that runs in CI.
- [Quick example](examples/quick/README.md) is a small program with a complete smoke test suite to copy.
- [Long example](examples/long/README.md) is a suite of slow tests for watching a run.
- [smk reference](docs/reference.md) covers every option, `smoke.zon` field, environment variable, exit code and isolation rule.
- [AI quick reference: add smoker to a project](docs/ai-bootstrap.md) is for an AI agent setting up a suite.
- [AI quick reference: move an existing smoke-test system to smoker](docs/ai-upgrade.md) is for an AI agent replacing a home-made runner.
- [How smoker works](docs/how-it-works.md) explains what smk does during a run.
- [Performance](docs/performance.md) gives smk's measured speed on large suites.

## Working on smoker

smoker is written in Zig. Run `mise install` first, then:

- `zig build` builds `zig-out/bin/smk`.
- `zig build test` runs the unit tests.
- `scripts/test-everything.sh run` runs every check whose files changed since it last passed: the unit tests, smk's own smoke tests, coverage and the Windows checks.

[Working on smoker](docs/development.md) covers each check, the source layout and releasing.
