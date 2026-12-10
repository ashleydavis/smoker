# term-ignored

A test that ignores SIGTERM after its timeout is killed with SIGKILL once the ten second grace period ends, so a hung test cannot hold a run forever.

Run it with `scripts/smoke-tests.sh term-ignored`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
