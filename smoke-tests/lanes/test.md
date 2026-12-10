# lanes

Tests run side by side up to the lane count, each in its own lane, and never more at once. Each test records when it started and ended in microseconds, with perl because macOS's date has no sub-second format, and the test counts how many ran at the same time, so the check holds however slowly smk itself runs, as it does under kcov.

Run it with `scripts/smoke-tests.sh lanes`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
