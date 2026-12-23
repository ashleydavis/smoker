# smk reference

This covers everything a suite author sets and sees: the suite's files, `smoke.toml`, the command line, the output, the report, exit codes, what each test gets and the rules every test follows. [How smoker works](how-it-works.md) explains what smk does inside a run.

## A suite on disk

```
smoke-tests/
  smoke.toml            The suite's settings. It marks the directory as a suite.
  setup.sh              Optional. It runs once before any test.
  teardown.sh           Optional. It runs once after every test has finished.
  lib/                  Shell helpers the tests source.
  version/              A test called version. A directory holding a test.sh is a test.
    test.sh             The test's script. smk runs it with bash.
    test.toml           Optional. The test's description and what it expects.
    test.md             What the test checks and why.
    config.yaml         A fixture the test copies into its own directory.
  deploy-with-config/   Another test, called deploy-with-config.
    test.sh             The test's script.
    test.md             What the test checks and why.
```

- A test is a directory in the suite that holds a `test.sh`. The directory's name is the test's name, made of letters, digits, `-`, `_` and `.`.
- Tests start in name order. Names that start with a number are ordered by that number, so `2-short` starts before `10-pickers`.
- `lib/` holds helpers and is skipped, as is every directory without a `test.sh`.
- A project with a second suite, such as tests against a live environment, gives it a directory of its own with its own `smoke.toml`, and runs it with `--suite`.

## smoke.toml

```toml
lanes = 5
timeout_seconds = 300
setup_timeout_seconds = 900
output = "lanes"
output_lines = 5
env_removed = ["MYTOOL_CONFIG", "MYTOOL_PROFILE"]

[[test_timeouts]]
name = "deploy-with-config"
seconds = 900

[[env]]
name = "NODE_ENV"
value = "testing"
```

Every field is optional; an empty file gives 5 lanes, a 300 second test timeout, a 900 second timeout for `setup.sh` and `teardown.sh`, and the lanes view with 5 lines a lane.

- `output` is `"lanes"` or `"full"`, the view described under [Watching a run](#watching-a-run). Left out, a run with more than one lane gets the lanes view and a one-lane run the full view.
- `output_lines` is how many lines of each running test the lanes view shows, from 1 to 100.
- `test_timeouts` gives named tests their own timeout, one `[[test_timeouts]]` table a test.
- `env` adds variables, one `[[env]]` table a variable, to the environment of `setup.sh`, every test and `teardown.sh`. It may set `PATH`, which is also where smk looks for `bash`. It may not set `TMPDIR`, `PWD` or a name starting with `SMK_`, which smk sets itself.
- `env_removed` takes variables out of that environment, so a developer's shell cannot leak settings into a run.

smk refuses a `smoke.toml` with a field it does not know or a value out of range, and names the field.

## test.toml

A test can have a `test.toml` beside its `test.sh`:

```toml
description = "Runs mytool --version and checks it prints a 1.x version."
expected = "The output holds a version starting with 1."
```

Both fields are optional, and so is the file.

- `description` says what the test does. `smk list` prints it under the test's name. A description of several lines goes between `"""` and `"""`.
- `expected` says what the test expects to happen when it passes.

`smk list` refuses a `test.toml` with a field it does not know, and names the test.

## Running tests

```
smk [options] [selection...]
```

- `smk` runs every test in 5 lanes.
- `smk list` prints every test, a blank line apart, each with its description from `test.toml` under its name, and runs none. `smk list 'create-*'` lists the tests a selection picks. `smk -- list` runs a test called `list`.
- `smk version` runs one test.
- `smk version,deploy` and `smk version deploy` run two.
- `smk 'create-*'` runs every test whose name starts with `create-`. `?` matches one character.
- `smk 3` runs the test whose name starts with `3-`, or the test named `3` if there is one.
- `smk --lanes 1 deploy` runs one test at a time with every line of its output on the terminal as it arrives, for debugging.
- `smk --output full` shows every line of every running test, each starting with its lane and test.

A pattern that matches no test stops smk before anything runs.

| Option | Meaning |
| --- | --- |
| `--lanes N` | Run up to N tests at once. |
| `--suite DIR` | Use the suite in DIR. Without it smk uses the nearest `smoke-tests/smoke.toml` in the working directory or a directory above it. |
| `--list` | Print the selected tests and run none. |
| `--repeat N` | Start N copies of each selected test at the same time, each in its own directory. Lanes rise to N if there are fewer, and a test's copies wait until there is a free lane for each. |
| `--fail-fast` | After the first failure start no more tests and stop the running ones. |
| `--keep` | Keep the directories of tests that passed. |
| `--timeout SECONDS` | Give every test this timeout, replacing `smoke.toml`'s test timeouts. |
| `--output lanes\|full` | Choose the view of running tests' output. |
| `--lines N` | Show N lines of each running test in the lanes view, from 1 to 100. |
| `--version`, `--help` | Print the version or the usage. |

The lane count comes from `--lanes`, then the `SMK_LANES` environment variable, then `smoke.toml`, then 5. The test timeout comes from `--timeout`, then `SMK_TIMEOUT_SECONDS`, then `smoke.toml`. The view and its line count come from `--output` and `--lines`, then `smoke.toml`.

## Watching a run

smk has two views of the tests that are running.

The lanes view is the default. On a terminal it keeps a block per lane at the bottom of the screen: a status line with a progress bar and the counts so far, then for each lane a spinner, the test running in it, how long it has run and its last 5 lines of output. The blocks are redrawn ten times a second while a test runs, so the spinners turn and the times count up, and each test's result line appears above them as it ends. Terminal colour codes and other control characters are taken out of the lines shown, and each line is cut to the terminal's width. When the output is not a terminal, as in CI, the screen cannot be redrawn, so each result line is followed by the test's last 5 lines instead.

```
PASSED    login (2.1s)
smk: [█████░░░░░░░░░░░░░░░] 3 of 12 finished, 2 running, 0 failed.
[1] ⠙ checkout (4.2s)
    POST /cart 200
    POST /checkout 201
[2] ⠹ search (1.3s)
    GET /search?q=shoes 200
```

The full view, `--output full`, prints every line of every running test as it arrives, starting with the lane and the test, so the tests' output is interleaved in the order it was written. A line is printed once it ends, so two tests' lines never mix. A one-lane run uses the full view unless told otherwise.

```
RUNNING   login (lane 1)
RUNNING   search (lane 2)
[1 login] POST /session 200
[2 search] GET /search?q=shoes 200
PASSED    login (2.1s)
```

In both views every test's whole output is also in its `output.log`.

On a terminal smk writes in colour: `PASSED` in green, `FAILED`, `TIMED OUT` and the counts of a run that did not pass in red, `STOPPED` in yellow, the running tests in cyan, and the test names `smk list` prints in bold cyan. Output to a file, a pipe or CI has no colour codes, and setting `NO_COLOR` to any value other than an empty one turns colour off on a terminal too. On Windows the spinner and the progress bar use plain ASCII characters, which every console shows.

## What a run does

1. smk makes a test runner directory, `smk-<run id>`, under `TMPDIR`, or under `/tmp` when `TMPDIR` is unset. A relative `TMPDIR` is taken from the working directory. The run id is the UTC start time and a random suffix, such as `20261207-040506-a1b2`.
2. `setup.sh` runs in the suite directory, if the suite has one. It builds what every test needs into `SMK_RUN_DIR`, and may leave a service running for the tests to use, with its output sent to a file; `teardown.sh` stops it. If `setup.sh` fails, no test runs.
3. The tests run in lanes. Each runs as `bash test.sh` in its own empty directory, with stdin from `/dev/null`. Its stdout and stderr go to `output.log` in that directory.
4. As each test ends smk prints its result line: `PASSED`, `FAILED` with the exit code or signal, `TIMED OUT` with its limit, or `STOPPED`.
5. A test fails when it exits non-zero, is killed by a signal or leaves a process running. smk kills every process a test leaves running, including those that left its process group with `setsid` or by turning themselves into daemons. A test past its timeout gets SIGTERM, then SIGKILL 10 seconds later if it is still running.
6. `teardown.sh` runs, if the suite has one, whatever happened before it: after a failure, a timeout, `--fail-fast`, Ctrl-C or an error that stops smk. After it, smk kills anything the run left running, such as a service `teardown.sh` did not stop, and fails the run if it found any.
7. smk prints [the report](#the-report). When every job passed it deletes the test runner directory; otherwise it keeps the failed tests' directories and prints where they are.

Ctrl-C, SIGTERM, SIGHUP (the terminal closing) or SIGQUIT stops the running tests, runs `teardown.sh` to the end and exits 130. On Windows, Ctrl-C and Ctrl-Break do the same.

| Exit code | Meaning |
| --- | --- |
| 0 | Every selected test passed. |
| 1 | A test, `setup.sh` or `teardown.sh` did not pass, or smk hit an error it could not carry on from. |
| 2 | A mistake on the command line, in `smoke.toml`, in a `test.toml` or in the suite, found before anything ran. |
| 130 | smk was stopped by Ctrl-C, Ctrl-Break, SIGTERM, SIGHUP or SIGQUIT. |

## The report

After the last test, and `teardown.sh`, smk prints a part for each test, `setup.sh` or `teardown.sh` that did not pass. Each part holds these, in order:

- The job's result line comes first.
- Its working directory follows. For a test this is its own directory, which smk keeps for you to look at.
- For a test, smk lists everything in its temporary directory (`$SMK_TEST_DIR/tmp`, where `TMPDIR` points), with each file's size.
- smk prints the job's `output.log`, or why the job could not start.
- For a test, smk prints every other file whose name ends in `.log` anywhere in its directory, up to 20 of them.

A log longer than 256 KB is printed from a line near its end, after a line giving how much was left out; the whole log stays in the file.

```
===== FAILED    checkout (exit 1, 4.6s)
Working directory: /tmp/smk-20261207-040506-a1b2/tests/checkout
Temporary directory: /tmp/smk-20261207-040506-a1b2/tests/checkout/tmp
    server.log (2104 bytes)
----- /tmp/smk-20261207-040506-a1b2/tests/checkout/output.log
POST /checkout 500
expected 201
----- /tmp/smk-20261207-040506-a1b2/tests/checkout/tmp/server.log
...
```

Then it lists every job that passed and every one that ran and did not pass, with their result lines, so the run ends with the failures just above the counts. Under each one that did not pass it gives the job's directory and its `output.log`, so you can find them without scrolling back. Last it prints the command that reruns the failed tests one at a time.

```
Passed (11):
    PASSED    login (2.1s)
    ...
Did not pass (1):
    FAILED    checkout (exit 1, 4.6s)
        Directory: /tmp/smk-20261207-040506-a1b2/tests/checkout
        Log:       /tmp/smk-20261207-040506-a1b2/tests/checkout/output.log

Passed 11, failed 1, timed out 0, stopped 0, not run 0.
Rerun the failures one at a time with: smk --lanes 1 checkout
```

## What a test gets

| Variable | Value |
| --- | --- |
| `SMK_TEST_NAME` | The test's name. |
| `SMK_TEST_DIR` | An empty directory that belongs to this copy of the test alone. It is also the working directory, and `PWD` names it. |
| `SMK_TEST_SOURCE_DIR` | The test's directory in the suite, where its fixtures are. Read it; never write to it. |
| `SMK_SUITE_DIR` | The suite directory, so a test can source `"$SMK_SUITE_DIR/lib/<file>.sh"`. |
| `SMK_RUN_DIR` | What `setup.sh` built. Read it; never write to it. |
| `SMK_RUN_ID` | Unique to this run and this copy of the test. Put it in the name of anything the test creates outside `SMK_TEST_DIR`. |
| `SMK_LANE` | The lane the test runs in, from 1 to the lane count, for log output. |
| `TMPDIR` | `$SMK_TEST_DIR/tmp`, so `mktemp` stays in the test's directory. |

`setup.sh` and `teardown.sh` get `SMK_SUITE_DIR`, `SMK_RUN_DIR` and `SMK_RUN_ID`.

## Isolation rules

A test can run beside any other test, and beside a copy of itself, when it follows these rules. Every test in a suite must follow them.

1. Write only inside `SMK_TEST_DIR`. Copy a fixture from `SMK_TEST_SOURCE_DIR` before changing it.
2. Never write to `SMK_RUN_DIR`, `SMK_SUITE_DIR` or anywhere else in the repository.
3. Listen only on port 0 and read back the port the system chose.
4. Put `SMK_RUN_ID` and `SMK_TEST_NAME` in the name of anything created outside the test directory: cloud resources, containers, queues, database names, lock files.
5. Delete what was created outside the test directory before exiting, on success and on failure, with `trap ... EXIT`.
6. Start no process that outlives the test, and wait for each one it stops. smk fails a test that leaves one, and kills it. A container or other process that a service such as Docker starts for the test belongs to that service, so the test stops it itself.
7. Depend on no other test: on its order, its output or its having run.
8. Read only global state that no other test changes: a developer's config file, a shared cloud resource other tests change and a device only one test can use at a time all break this rule.

`smk --repeat 2 <test>` starts two copies of a test at once, which finds most breaches of rules 1 to 4.

## On Windows

smk runs its tests with the bash that [Git for Windows](https://gitforwindows.org) installs. Run smk from Git Bash, which puts that bash first on the PATH. Windows' own `C:\Windows\System32\bash.exe` starts bash inside WSL, which takes Linux paths, so it must come after Git's bash on the PATH.

smk gives tests Windows paths, such as `C:\Users\me\AppData\Local\Temp\smk-20261207-040506-a1b2\tests\version`, in `SMK_TEST_DIR` and the other variables. Git Bash accepts them wherever a path goes. The test runner directory goes under `TMPDIR`, then `TEMP`, which Windows sets for every user.

smk runs each test in a Windows job object, which holds every process the test starts. That changes two things:

- smk finds every process a test leaves running, however it was started, and kills it.
- A test past its timeout, or stopped by `--fail-fast` or Ctrl-C, ends at once, so its `trap ... EXIT` does not run. Delete what a test made outside its directory at the start of the next run as well, or in `teardown.sh`.
