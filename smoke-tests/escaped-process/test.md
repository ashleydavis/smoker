# escaped-process

A process that leaves the test's process group with `setsid`, and keeps the test's output pipe open, is still found by the test's `SMK_TEST_DIR` in its environment. smk kills it, fails the test and does not wait on the pipe the process held.

`setup.sh` may leave a process running for the tests to use and `teardown.sh` to stop. With no `teardown.sh` to stop it, smk kills it once the run has ended and fails the run.

A process that clears its environment as well has no `SMK_TEST_DIR` to be found by. On Linux smk becomes its parent when the test exits, so the sweep at the end of the run kills it and fails the run. macOS has no way to find it, so there the test ends it itself. Such a process that keeps writing to the output pipe cannot hold up smk either: smk stops copying the output after two seconds and says so in the log.

Run it with `scripts/smoke-tests.sh escaped-process`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
