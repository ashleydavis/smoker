# setup-teardown

setup.sh runs once before the tests in the suite directory and builds into SMK_RUN_DIR, the tests read what it built, and teardown.sh runs once after them. With one lane their output is shown too.

Run it with `scripts/smoke-tests.sh setup-teardown`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
