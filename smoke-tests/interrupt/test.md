# interrupt

SIGINT (Ctrl-C) stops the running tests with SIGTERM, starts no more, still runs teardown.sh to the end and exits 130. SIGTERM, which a cancelled CI job sends, SIGHUP, which a closed terminal sends, and SIGQUIT do the same. On Linux, where smk runs the suite in a process of its own, a SIGKILL to smk, which cannot be caught, still stops the run there the same way, even when smk was started with SIGTERM ignored. A signal smk was started with ignored, as `nohup` starts it with SIGHUP, stays ignored and the run goes on.

Run it with `scripts/smoke-tests.sh interrupt`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
