# windows-checks.sh

Checks smk's Windows build, on Windows, in Git for Windows' bash. It runs `smk.exe` on two small suites in `scripts/windows-checks/` and checks the result smk reports for each test:

- `suite/` has a test that passes, one that fails, one that leaves a process running and one that runs past its timeout, with a `setup.sh` and a `teardown.sh`.
- `service-suite/` has a `setup.sh` that leaves a process running, which the sweep at the end of the run kills and fails the run for.

```
scripts/windows-checks.sh
```

It checks the smk named by `SMK_UNDER_TEST`, or `zig-out/bin/smk.exe`. The unit tests run with `zig build test` in the Windows workflows, so this script leaves them out.

Each run's output and exit code go to `tmp/windows-checks/`. A check that fails prints what it expected and smk's output.

smk's own smoke tests send POSIX signals and start POSIX tools, so they run on Linux and macOS, and on Windows these checks take their place.
