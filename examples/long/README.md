# long: watching a smoker run

This suite runs 25 slow tests in 5 lanes, so the lanes view stays on the screen long enough to watch: a spinner and a time for each running test, its latest output, and a progress bar on the status line. Each test sleeps for 4 to 9 seconds, printing a line a second, and the whole run takes about half a minute. [The quick example](../quick/README.md) shows how to lay out a suite for a real program.

## Run it

From a clone of the smoker repository, build smk first and run that build:

```
zig build
cd examples/long
../../zig-out/bin/smk
```

With smk installed, run `smk` in this directory instead.

To see what smk reports for a test that did not pass, set `SHOW_FAILURE=1`, which makes `orders-delete` fail:

```
SHOW_FAILURE=1 ../../zig-out/bin/smk
```

The report at the end prints that test's output and lists it under `Did not pass` with its directory and its `output.log`, which smk keeps for you to look at.

## Layout

```
long/
  smoke-tests/
    smoke.toml          The suite's settings. It runs the tests in 5 lanes.
    lib/
      steps.sh          Helpers the tests source. run_steps prints a line and sleeps a second for each step.
    accounts-create/
      test.sh           A test that takes a few seconds.
    accounts-delete/    Another test, with its test.sh. The suite has 25 of them.
```
