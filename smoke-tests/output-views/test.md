# output-views

The two ways smk shows running tests. The lanes view on a terminal redraws a block per lane with the last lines of its test's output, and away from a terminal prints those lines under each result line. The full view prints every line with its lane and test. `--output`, `--lines` and smoke.toml choose between them. On a terminal the results are in colour, and `NO_COLOR` turns colour off.

The terminal part runs smk under `script`, which gives it a terminal, so the suite needs `script` on the PATH: util-linux provides it on Linux and macOS ships it.

Run it with `scripts/smoke-tests.sh output-views`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
