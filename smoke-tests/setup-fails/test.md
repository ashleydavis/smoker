# setup-fails

When setup.sh fails no test runs, teardown.sh still runs, setup's log is printed and smk exits 1.

Run it with `scripts/smoke-tests.sh setup-fails`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
