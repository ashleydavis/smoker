# smoke-tests.sh

Builds smk with `zig build` and runs smk's own smoke tests, in `smoke-tests/`, with the smk it built. Each smoke test makes a small project with a suite of its own, runs the smk under test on it and checks what smk printed and did.

```
scripts/smoke-tests.sh all
scripts/smoke-tests.sh <smk options and selection>
```

- `all` runs every smoke test. Options after it go to smk: `scripts/smoke-tests.sh all --lanes 1`.
- Anything else is passed to smk as it is: `scripts/smoke-tests.sh --lanes 1 interrupt`.

The tests run the smk named by `SMK_UNDER_TEST`. When it is not set, this script builds smk and uses that build. `scripts/coverage.sh` sets it to `scripts/kcov-smk.sh` and builds smk itself.

Test runner directories, and the files of failed tests, go in `tmp/smoke-runs/`.
