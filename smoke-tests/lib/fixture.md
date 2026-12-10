# fixture.sh

The helpers every smk smoke test sources. Each test builds a small project with a suite of its own inside its test directory, runs the smk under test on it and checks the exit code and what smk printed. A failed check prints smk's output and fails the test. The test runner directories the smk under test makes go in the test's own directory, so tests never share them.

The smk under test is `$SMK_UNDER_TEST`, which `scripts/smoke-tests.sh` sets. Sourced outside a run of smk, the file prints how to run the tests and exits 2.
