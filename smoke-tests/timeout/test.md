# timeout

A test past its timeout is stopped with SIGTERM and reported as timed out with its limit. The timeout comes from smoke.toml's test_timeouts, from --timeout, or from SMK_TIMEOUT_SECONDS. A process of the test that takes a moment to stop after SIGTERM keeps the grace period SIGTERM began, even when the test's main process ends first. A process that left the test's process group gets SIGTERM too.

Run it with `scripts/smoke-tests.sh timeout`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
