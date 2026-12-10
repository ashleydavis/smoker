# trap-cleanup

A test whose `EXIT` trap kills a process it started, without waiting for it to end, passes: smk gives the process a moment to finish exiting before counting it as left running. The process takes a tenth of a second to exit after SIGTERM. smk keeps copying output meanwhile, so a process that writes more than a pipe holds as it stops, 300 kilobytes here, does not block on the full pipe and get counted as left running.

Run it with `scripts/smoke-tests.sh trap-cleanup`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
