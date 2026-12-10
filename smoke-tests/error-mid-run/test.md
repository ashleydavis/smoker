# error-mid-run

An error smk cannot carry on from, hit while tests run, stops every running test and what it left, still runs `teardown.sh`, and then stops smk with a sentence naming the error. Here a test makes the run's tests directory read-only, so smk cannot make the next test's directory.

Run it with `scripts/smoke-tests.sh error-mid-run`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
