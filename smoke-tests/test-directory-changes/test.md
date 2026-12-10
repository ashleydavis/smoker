# test-directory-changes

A test owns its directory and may leave anything in it. Directories it may not write, such as a Go module cache, are still deleted with the test runner directory when every test passes. A failing test that deletes its own `output.log` and leaves a directory smk may not open still gets its report, with lines noting the log is gone and the directory could not be read, and the run's summary follows.

Run it with `scripts/smoke-tests.sh test-directory-changes`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
