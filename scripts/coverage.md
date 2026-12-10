# coverage.sh

Measures smk's line coverage with [kcov](https://github.com/SimonKagstrom/kcov) and fails unless every line of smk's code in `src/` ran. The unit tests' own `.test.zig` files are left out of the count.

```
scripts/coverage.sh run
```

1. Builds smk and the unit test binary with `zig build -Dcoverage=true`, which uses the LLVM backend because kcov reads its debug information.
2. Runs the unit tests under kcov.
3. Runs smk's smoke tests with `SMK_UNDER_TEST` set to `scripts/kcov-smk.sh`, so every smk a smoke test starts runs under kcov.
4. Merges every run into `tmp/coverage/merged/kcov-merged/`, prints the percentage and lists each line no test reached as `file:line`.

kcov must be on the PATH. It runs on Linux.
