# inherited-child

A child smk had before its run began, such as a mock server a CI script started before running smk in its place, is not the run's: the run passes and the child keeps running. Nor is what that child starts: here it starts a process and exits at once, as a program that turns itself into a daemon does, and the process keeps running too.

Under `scripts/coverage.sh` the smk being measured is kcov's child, so it has no inherited child and the test has nothing to check; a unit test covers the code that leaves inherited children alone.

Run it with `scripts/smoke-tests.sh inherited-child`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
