# kcov-smk.sh

Runs smk under [kcov](https://github.com/SimonKagstrom/kcov), passing every argument to smk and exiting with smk's exit code. `scripts/coverage.sh` points `SMK_UNDER_TEST` at this script, so every smoke test that runs smk adds the lines it reached to the coverage report.

```
SMK_COVERAGE_DIR=<dir> SMK_BINARY=<smk> SMK_SOURCE_DIR=<src> scripts/kcov-smk.sh [smk arguments]
```

- `SMK_COVERAGE_DIR`: the directory each run's kcov output goes in, one new directory per run, so runs in parallel never share one.
- `SMK_BINARY`: the smk to run, built with `zig build -Dcoverage=true`.
- `SMK_SOURCE_DIR`: smoker's `src/`, the only source kcov reports on.
