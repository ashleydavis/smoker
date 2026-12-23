# environment

Each test gets the SMK_ variables, a TMPDIR inside its own directory, its directory as its working directory and /dev/null as stdin; smoke.toml's env adds variables and env_removed takes them away; the rest of smk's environment passes through.

Run it with `scripts/smoke-tests.sh environment`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
