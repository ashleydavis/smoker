# AI quick reference: move an existing smoke-test system to smoker

Instructions for an AI agent replacing a project's own smoke-test runner with smoker. The result runs the same checks with `smk`, smoker's command, side by side in lanes, with the old runner deleted. Read [the bootstrap reference](ai-bootstrap.md) first for smoker's facts and isolation rules.

## What existing systems look like

Home-made smoke-test systems usually have some of these parts. Find each one in the project before changing anything:

| Existing part | Where it goes in smoker |
| --- | --- |
| A runner script that loops over test scripts or numbered scenario directories, counts passes and failures and prints a summary | `smk` itself. Delete the runner. |
| One script holding many tests as functions or sections | One directory per test, each with its own `test.sh`. |
| Numbered scenario directories, such as `01-login/` | Test directories with the same names. smk orders tests by a leading number. |
| A `lib/` or `helpers/` directory of shell functions | `smoke-tests/lib/`, sourced from `$SMK_SUITE_DIR/lib/`. Keep the helpers; remove the ones below. |
| Per-platform helper files | Keep them in `lib/` and pick one by `uname` in a helper. |
| Helpers that make and delete temporary directories | Delete them. Use `$SMK_TEST_DIR`, or `mktemp`, which uses `$TMPDIR` inside the test's directory. smk deletes the directories of tests that pass and keeps those of tests that fail. |
| Helpers that record started processes or process groups and kill them at the end | Delete them. smk finds and kills what a test leaves running and fails the test, so a test must stop and `wait` for what it starts itself. |
| A build step at the start of the runner | `smoke-tests/setup.sh`, copying the build into `$SMK_RUN_DIR`. |
| Cleanup at the end of the runner | `smoke-tests/teardown.sh`. |
| Separate local and live suites, or suites selected by an argument | One suite directory each, each with its own `smoke.toml`, run with `smk --suite <dir>`. |
| Environment variables the runner sets for every test | `env` in `smoke.toml`. |
| Variables the runner clears so a developer's shell cannot leak in | `env_removed` in `smoke.toml`. |
| A per-test timeout in the runner | `timeout_seconds` and `test_timeouts` in `smoke.toml`. |
| A way to run one test, such as an argument to the runner | `smk <name>`, `smk '<glob>'` or `smk <number>`. |
| Verbose or debug flags | `smk --lanes 1 <name>` shows every line of the test's output. |
| `package.json` scripts, Makefile targets or CI steps that call the runner | The same names, calling `smk` with the matching options. |

## Steps

1. Record the baseline. Run the existing system and write down which tests pass and which fail, and how long it takes. The move must not change that result.
2. Install smk as in the bootstrap reference, and make the suite directory with `smoke.toml`. Keep the existing directory name if it is `smoke-tests/`; otherwise make `smoke-tests/` and move the tests in.
3. Move each test into a directory of its own with a `test.sh`. A test written as a function becomes the body of its `test.sh`. Keep its name, and keep any number in front of it.
4. Write a `test.md` for each test from its comments: what it checks and why, and `smk <name>` to run it alone.
5. Make each test self-contained:
    - Put `set -euo pipefail` at the top, and a source line for each helper the test uses.
    - Replace reads and writes of shared temporary paths with paths under `$SMK_TEST_DIR`.
    - Replace fixed ports with port 0, and read back the chosen port.
    - Put `$SMK_RUN_ID` in the names of cloud resources, containers, databases and lock files.
    - Add `trap ... EXIT` cleanup for anything made outside the test's directory.
    - Stop and `wait` for every background process before the test exits.
    - Remove every dependence on another test having run, or on order. A test that needs state another test made builds that state itself, or the state moves to `setup.sh`.
6. Move the runner's build and preparation into `setup.sh` and its cleanup into `teardown.sh`. Tests read what `setup.sh` built from `$SMK_RUN_DIR` and never write to it.
7. Move the runner's environment settings and timeouts into `smoke.toml`.
8. Delete the helpers smk replaces: temporary-directory helpers, process tracking and killing, pass and fail counting, summaries and result printing.
9. Point every script, Makefile target and CI step that ran the old runner at `smk`, keeping their names. A script that ran the live suite runs `smk --suite <live suite dir>`.
10. Delete the old runner.
11. Update the project's README and any docs that described the old runner: how to run the suite, one test, and the live suite.

## Checks before finishing

1. `smk --list` lists every test the old system had.
2. `smk --lanes 1` gives the baseline's result: the same tests pass and fail.
3. `smk` gives the same result. A test that passes with one lane and fails in parallel breaks an isolation rule; fix the test, never the lane count.
4. `smk --repeat 2` passes for every test that passed in the baseline.
5. A search of the project finds no remaining call to the old runner or to the deleted helpers.
