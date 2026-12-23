# config-errors

Every mistake in smoke.toml, in the suite or in SMK_LANES stops smk with exit code 2 and a sentence naming it, before any test starts.

Run it with `scripts/smoke-tests.sh config-errors`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
