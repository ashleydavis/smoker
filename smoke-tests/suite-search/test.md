# suite-search

smk finds smoke-tests/smoke.toml from any directory inside the project, --suite picks another suite, the rerun command keeps --suite, and with no suite to be found smk says where it looked.

Run it with `scripts/smoke-tests.sh suite-search`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
