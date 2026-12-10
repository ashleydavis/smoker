# check.sh

Runs one of smoker's checks and, when it passes, records that check's baseline with [what-changed](https://github.com/ashleydavis/what-changed), so `scripts/test-everything.sh` runs it again only after a file it watches changes.

```
scripts/check.sh <compile|test|smoke|coverage|windows>
```

- `compile`: `zig build compile`, which compiles smk and its unit tests for Linux, macOS and Windows.
- `test`: the unit tests, `zig build test`.
- `smoke`: smk's own smoke tests, `scripts/smoke-tests.sh all`.
- `coverage`: both suites under kcov, failing below 100% line coverage, `scripts/coverage.sh run`.
- `windows`: smk's Windows build under Wine in Docker, `scripts/windows-checks.sh wine`.

A check that fails records nothing. The paths each check watches are in `what-changed.yaml`.
