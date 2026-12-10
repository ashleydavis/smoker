# teardown-error

An error that stops smk while it runs `teardown.sh` still lets the final sweep kill what the run left running, here a service `setup.sh` started, and smk then stops with the error. A test makes the suite directory unreadable, so smk cannot look for `teardown.sh`.

Run it with `scripts/smoke-tests.sh teardown-error`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
