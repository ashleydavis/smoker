# AI quick reference: add smoker to a project

Instructions for an AI agent adding a smoker smoke-test suite to a project that has none. Follow the steps in order. Every command runs from the project's root.

## Goal

A `smoke-tests/` suite that runs the project's real program the way a user does, passes with `smk`, passes with `smk --lanes 1`, and passes with `smk --repeat 2`, run from the project's scripts and CI.

## Facts

- `smk` is the command. It finds the nearest `smoke-tests/smoke.toml` from the working directory up.
- A test is a directory in the suite holding `test.sh`, run as `bash test.sh`. Exit 0 passes.
- Directory names are the test names: letters, digits, `-`, `_`, `.`. A leading number orders tests, so `2-x` starts before `10-y`.
- `lib/` in the suite holds shared helpers and is skipped as a test.
- `setup.sh` runs once in the suite directory before the tests; `teardown.sh` runs once after them, always.
- Each test runs in its own empty directory, `SMK_TEST_DIR`, which is its working directory. `TMPDIR` is `$SMK_TEST_DIR/tmp`.
- Other variables: `SMK_TEST_SOURCE_DIR` (the test's directory in the suite, for fixtures), `SMK_SUITE_DIR`, `SMK_RUN_DIR` (what `setup.sh` built), `SMK_RUN_ID` (unique to the run and the copy), `SMK_TEST_NAME`, `SMK_LANE`.
- `smoke.toml` fields, all optional: `lanes`, `timeout_seconds`, `setup_timeout_seconds`, `test_timeouts` (`[[test_timeouts]]` tables with `name = "x"` and `seconds = 900`), `env` (`[[env]]` tables with `name = "N"` and `value = "v"`), `env_removed` (`["NAME"]`), `output` (`"lanes"` or `"full"`), `output_lines`. The file is TOML.
- smk fails a test that leaves a process running and kills the process.

## Steps

1. Read the project's README, build scripts and entry points. Find the program a user runs and how it is built.
2. Install smk. If the project has `mise.toml`, add `"github:ashleydavis/smoker" = "<latest release>"` under `[tools]` and run `mise install`. Otherwise tell the user to install smk from the releases page.
3. Make an empty `smoke-tests/smoke.toml`. Add `env_removed` for any variables from a developer's shell that change the program's behaviour.
4. If the program needs building, write `smoke-tests/setup.sh`: `set -euo pipefail`, build from the project root, copy the result into `$SMK_RUN_DIR`. Tests run the copy in `$SMK_RUN_DIR`, never the project's own build output.
5. If `setup.sh` starts a service, write `smoke-tests/teardown.sh` to stop it and wait for it to exit.
6. Write `smoke-tests/lib/` helpers for repeated checks, such as `expect_contains` and `expect_exit_code`. Tests source them with `source "$SMK_SUITE_DIR/lib/<file>.sh"`.
7. Write one test per user-visible behaviour: `smoke-tests/<name>/test.sh` and `smoke-tests/<name>/test.md`. Start with the program's version or help output, then its main commands. Each `test.sh` follows these rules:
    - It starts with `#!/usr/bin/env bash`, a comment describing what it checks, and `set -euo pipefail`.
    - It echoes what it runs and what it got, so a failure log explains itself.
    - It exits non-zero with a message on the first wrong result.
8. Each `test.md` has the test's name as its heading, then what it checks and why, then how to run it alone: `smk <name>`. Each test may also have a `test.toml` with a `description` of what it does and what is `expected`, which `smk list` shows.
9. Apply the isolation rules to every test:
    - Write only inside `SMK_TEST_DIR`. Copy fixtures from `SMK_TEST_SOURCE_DIR` before changing them.
    - Never write to the suite, the repository or `SMK_RUN_DIR`.
    - Listen only on port 0 and read back the chosen port.
    - Put `SMK_RUN_ID` in the name of anything made outside the test's directory.
    - Delete what was made outside with `trap ... EXIT`.
    - Stop and `wait` for every process the test starts.
    - Depend on no other test, and read no global state another test changes.
10. Add a script to the project, such as `"test:smoke": "smk"` in `package.json` or a `smoke` target in a Makefile, and a CI step that runs it after the tools are installed.
11. Add a short section to the project's README naming the suite, how to run it, and how to run one test.

## Checks before finishing

Run each and fix every failure before moving on:

1. `smk --list` lists every test.
2. `smk --lanes 1` passes. A failure here is a broken test or a real bug in the program: read the report, fix the test or report the bug.
3. `smk` passes. A test that passes with one lane and fails in parallel breaks an isolation rule.
4. `smk --repeat 2` passes. A failure here means two copies of a test collide.

## Reading a failure

At the end of a run smk prints, for each test that did not pass, its result line, its working directory, the files in its temporary directory, its `output.log` and every other `.log` file in its directory. It then lists passed and failed tests and prints a command that reruns the failures one at a time with every line of output shown.
