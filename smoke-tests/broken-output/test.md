# broken-output

When smk cannot write its output, because the program reading it has exited, it stops the run as Ctrl-C does: no test is left running, `teardown.sh` still runs, and smk exits 1 with a sentence on stderr naming the error.

Run it with `scripts/smoke-tests.sh broken-output`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
