# interrupt-during-setup

SIGINT while setup.sh runs stops setup, runs no test, still runs teardown.sh and exits 130.

Run it with `scripts/smoke-tests.sh interrupt-during-setup`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
