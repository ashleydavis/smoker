# selection

Names, comma-separated lists, globs and numbers select tests, in suite order; a pattern that matches nothing stops the run before it starts; --list prints the selection; `--` lets a selection start with a hyphen.

Run it with `scripts/smoke-tests.sh selection`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
