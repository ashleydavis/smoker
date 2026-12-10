# passing-suite

A suite whose tests all pass: smk prints a PASSED line for each with the test's last lines of output under it, the list of results, the summary and exit code 0, and deletes the test runner directory.

Run it with `scripts/smoke-tests.sh passing-suite`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
