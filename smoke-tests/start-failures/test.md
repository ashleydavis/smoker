# start-failures

A test whose PATH holds no bash, or holds a bash that cannot run, fails without starting, with the reason in its report, and the other tests still run. A bash smk may not run is passed over for the next one on the PATH, as a shell does.

Run it with `scripts/smoke-tests.sh start-failures`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
