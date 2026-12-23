# Adding smoker to a project

This guide takes a project from no smoke tests to a suite that runs on every developer's machine and in CI. A smoke test runs the project's real program the way a user does and checks the result. Each test is a bash script in a directory of its own, and `smk`, smoker's command, runs them side by side.

## 1. Install smk

With [mise](https://mise.jdx.dev), add smk to the project's `mise.toml`, locked to a release, and run `mise install`:

```toml
[tools]
"github:ashleydavis/smoker" = "1.0.0"
```

Without mise, download the archive for your platform from the [releases](https://github.com/ashleydavis/smoker/releases), extract `smk` (`smk.exe` on Windows) and put it on the PATH. smk runs on Linux, macOS and Windows and needs `bash`. On Windows that is the bash [Git for Windows](https://gitforwindows.org) installs: run smk from Git Bash. The reference's [On Windows](reference.md#on-windows) section gives the differences there.

Check it:

```
smk --version
```

## 2. Make the suite

A suite is a directory holding a `smoke.toml`. Make `smoke-tests/` at the root of the project:

```
mkdir smoke-tests
touch smoke-tests/smoke.toml
```

An empty `smoke.toml` takes every default: 5 lanes, a 5 minute timeout a test, a 15 minute timeout for `setup.sh` and `teardown.sh`. smk finds the suite from any directory inside the project.

## 3. Write the first test

A test is a directory in the suite with a `test.sh`. Its name is the directory's name. Make one that runs the project's program and checks its output; replace `mytool` with your program:

```
mkdir smoke-tests/version
```

`smoke-tests/version/test.sh`:

```bash
#!/usr/bin/env bash
#
# mytool --version prints the version from package.json.
#
set -euo pipefail

output="$(mytool --version)"
echo "$output"
if [[ "$output" != *"1."* ]]; then
    echo "Expected a 1.x version, got: $output"
    exit 1
fi
```

`smoke-tests/version/test.md`:

```markdown
# version

`mytool --version` prints the version from `package.json`. Run it with `smk version`.
```

A test can also have a `test.toml` saying what it does and what it expects, and `smk list` shows each test's description. `smoke-tests/version/test.toml`:

```toml
description = "Runs mytool --version and checks it prints a 1.x version."
expected = "The output holds a version starting with 1."
```

A test passes when `test.sh` exits 0. Everything it prints goes to its log, and the last lines show while it runs. Run it:

```
smk
```

## 4. Know what a test gets

Each test runs in a fresh, empty directory of its own, which is also its working directory. smk sets these variables:

| Variable | Use |
| --- | --- |
| `SMK_TEST_DIR` | The test's own directory. Write everything here. |
| `TMPDIR` | `$SMK_TEST_DIR/tmp`, so `mktemp` stays inside the test's directory. |
| `SMK_TEST_SOURCE_DIR` | The test's directory in the suite, for fixtures. Copy them before changing them. |
| `SMK_SUITE_DIR` | The suite directory, for sourcing helpers from `lib/`. |
| `SMK_RUN_DIR` | What `setup.sh` built, such as the compiled program. |
| `SMK_RUN_ID` | Unique to this run and this copy of the test. Put it in the name of anything made outside the test's directory. |
| `SMK_TEST_NAME`, `SMK_LANE` | The test's name and the lane it runs in. |

## 5. Share helpers

Put shell functions the tests share in `smoke-tests/lib/`. smk skips that directory when it looks for tests. A test sources them:

```bash
source "$SMK_SUITE_DIR/lib/assert.sh"
```

`smoke-tests/lib/assert.sh`:

```bash
# Fails the test unless the text in $1 holds the text in $2.
expect_contains() {
    if [[ "$1" != *"$2"* ]]; then
        echo "Expected to find: $2"
        echo "In: $1"
        exit 1
    fi
}
```

## 6. Build once with setup.sh

When the tests need the program built, build it once for the whole run in `smoke-tests/setup.sh`, which runs in the suite directory before any test:

```bash
#!/usr/bin/env bash
set -euo pipefail
cd ..
npm run build
cp -R dist "$SMK_RUN_DIR/dist"
```

The tests then run `"$SMK_RUN_DIR/dist/mytool"`. If `setup.sh` fails, no test runs. A `teardown.sh` runs after the last test, after a failure and after Ctrl-C too, to stop or delete what `setup.sh` started.

## 7. Follow the isolation rules

Tests run side by side, so each must be able to run beside any other test and beside a copy of itself:

1. Write only inside `SMK_TEST_DIR`.
2. Never write to the suite or anywhere else in the repository.
3. Listen only on port 0 and read back the port the system chose.
4. Put `SMK_RUN_ID` in the name of anything made outside the test's directory, such as cloud resources, containers and database names.
5. Delete what was made outside the test's directory with `trap ... EXIT`, so it goes on failure too.
6. Stop every process the test starts before it exits. smk fails a test that leaves one running, and kills it.
7. Depend on no other test.

Check a test against the rules by running two copies of it at once:

```
smk --repeat 2 version
```

## 8. Run the tests

| Command | What it does |
| --- | --- |
| `smk` | Runs every test in 5 lanes. |
| `smk version deploy` | Runs two tests. |
| `smk 'create-*'` | Runs every test whose name starts with `create-`. |
| `smk --lanes 1 version` | Runs one test at a time and shows every line of its output, for debugging. |
| `smk --output full` | Shows every line of every running test, each starting with its lane and test. |
| `smk --lines 10` | Shows 10 lines of each running test in the lanes view. |
| `smk list` | Lists the tests, each with its description, and runs none. |
| `smk --list` | Lists the tests' names and runs none. |
| `smk --fail-fast` | Stops at the first failure. |
| `smk --keep` | Keeps the directories of tests that passed, to look at. |

While the tests run, the lanes view shows a block for each lane with the test in it and its last lines of output. When the run ends, smk prints, for each test that did not pass, its working directory, what its temporary directory holds and every log it wrote. Then it lists the tests that passed and those that did not, prints the counts and prints a command that reruns the failures one at a time. The exit code is 0 when every test passed and 1 when any did not.

## 9. Add it to the project's scripts and CI

Give the suite a name in the project's scripts, so developers run it the same way. In `package.json`:

```json
{
    "scripts": {
        "test:smoke": "smk"
    }
}
```

In a GitHub Actions workflow, install the project's tools with mise and run the suite:

```yaml
- uses: jdx/mise-action@v2
- run: smk
```

In CI the output is not a terminal, so the lanes view prints each test's last lines under its result line instead of redrawing them.

## 10. A second suite

Tests that need a live environment, or run too long for every change, go in a suite of their own, such as `smoke-tests-live/` with its own `smoke.toml`. Run it with:

```
smk --suite smoke-tests-live
```

## More

- The [smk reference](reference.md) covers every option, `smoke.toml` field and exit code.
- [How smoker works](how-it-works.md) explains what happens during a run.
- [Performance](performance.md) gives smk's measured speed.
