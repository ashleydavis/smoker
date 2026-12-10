# failing-test

A test that exits non-zero fails: smk prints its exit code, then at the end its working directory, what its temporary directory holds and every log it wrote, the lists of results, the rerun command and exit code 1, and keeps the failed test's directory while deleting the passed one's.

Run it with `scripts/smoke-tests.sh failing-test`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
