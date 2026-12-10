# leftover-process

A test that exits while a process it started is still running fails, its log says so, and smk kills the process.

Run it with `scripts/smoke-tests.sh leftover-process`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
