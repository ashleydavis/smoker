# quick: a small smoker example

`greet` is a tiny command line program with a smoke test suite that smk runs in well under a second. Copy its layout when adding smoke tests to a project of your own. [The long example](../long/README.md) shows a run with slower tests.

## Run it

With smk installed, run the suite from this directory:

```
smk
```

From a clone of the smoker repository, build smk first and run that build:

```
zig build
cd examples/quick
../../zig-out/bin/smk
```

smk prints a result line for each test with its last lines of output, then the counts. These show other parts of smk:

| Command | What it shows |
| --- | --- |
| `smk --output full` | Every line of every test as it arrives, with its lane and test. |
| `smk hello` | One test on its own. |
| `smk --repeat 2` | Two copies of every test at once. |
| `smk --list` | The tests, without running them. |

To see the report for a failure, change `Hello` to `Hi` in `src/greet.sh` and run `smk` again. Change it back afterwards.

## Layout

```
quick/
  VERSION               The program's version, which the build stamps into it.
  src/
    greet.sh            The program's source.
  smoke-tests/
    smoke.toml          The suite's settings. It gives each test a minute.
    setup.sh            The build, run once before the tests. It puts the program in SMK_RUN_DIR.
    lib/
      greet.sh          Helpers the tests source. greet runs the program and expect_equal checks output.
    hello/
      test.sh           A test that checks the greeting.
      test.md           It says what the test checks and why.
    no-name/            Another test, with its test.sh and test.md.
    version/            Another test, with its test.sh and test.md.
```

## How the tests are written

- `setup.sh` builds the program once into `SMK_RUN_DIR`, so the tests run the build instead of each building it.
- Every test sources `lib/greet.sh` and runs the program through its `greet` function.
- Each test prints what the program printed, so the output shows under its result line and in its `output.log`.
- A test fails by exiting non-zero. `expect_equal` prints what it expected and what it got, then exits 1.

The [smk reference](../../docs/reference.md) covers every setting, variable and rule these tests use.
