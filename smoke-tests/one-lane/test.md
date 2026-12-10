# one-lane

With one lane, tests run one after another in the full view: a RUNNING line before each, then its output as it arrives, each line starting with the lane and the test, then its result line. The failure details at the end print the failed test's log again.

Run it with `scripts/smoke-tests.sh one-lane`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
