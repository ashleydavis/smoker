# test-everything.sh

Runs every check whose watched files changed since it last passed, as [what-changed](https://github.com/ashleydavis/what-changed) reports them, one after another, stopping at the first failure. The pre-commit hook runs it.

```
scripts/test-everything.sh run
scripts/test-everything.sh plan
```

- `run`: runs each changed check with `scripts/check.sh`, which records the check's baseline when it passes.
- `plan`: prints the checks `run` would run and runs none.

The checks and the paths each one watches are in `what-changed.yaml`. A change that no check watches, such as a change to the docs alone, runs nothing.
