# performance.sh

Measures how fast `smk`, smoker's command for running smoke tests, runs a large suite of quick tests and writes the results to `docs/performance.md`.

```
scripts/performance.sh run
scripts/performance.sh run 200 2000
```

The numbers after `run` are the sizes of the suites to measure; without them the script measures suites of 100, 500 and 1000 tests.

For each size the script builds smk with ReleaseSafe and generates a suite of quick tests in `tmp/performance/`. It then times these runs:

- A plain bash loop runs each test one after another, as the baseline.
- `smk --lanes 1` runs one test at a time.
- `smk --lanes 8` runs tests in parallel, once with the lanes view and once with the full view.

On the largest suite it also times a range of lane counts. Each time is the median of several runs. The script deletes `tmp/performance/` when it finishes.

It needs bash, perl and awk. The tests it generates do no waiting, so the times are what running a test costs, and none of it is a test's own work. Numbers from different machines differ; run the script on yours to compare.
