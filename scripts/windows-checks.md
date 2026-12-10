# windows-checks.sh

Checks smk's Windows build. It runs the unit tests built for Windows, then runs `smk.exe` on two small suites in `scripts/windows-checks/` and checks the result smk reports for each test:

- `suite/` has a test that passes, one that fails, one that leaves a process running and one that runs past its timeout, with a `setup.sh` and a `teardown.sh`.
- `service-suite/` has a `setup.sh` that leaves a process running, which the sweep at the end of the run kills and fails the run for.

```
scripts/windows-checks.sh native|wine
```

- `native` runs on Windows, in Git for Windows' bash. It checks the smk named by `SMK_UNDER_TEST`, or `zig-out/bin/smk.exe`. The unit tests run with `zig build test` on Windows, so this mode leaves them out.
- `wine` runs on Linux. It cross-builds smk and its unit tests for Windows and runs both under Wine, in a Docker image built from `scripts/windows-checks/Dockerfile`, which holds Wine and Git for Windows' bash. It needs Docker.

Each run's output and exit code go to `tmp/windows-checks/`. A check that fails prints what it expected and smk's output.

The tests use only bash's own commands, because Git for Windows' bash under Wine cannot start other programs. smk's own smoke tests send POSIX signals and start POSIX tools, so they run on Linux and macOS, and on Windows these checks take their place.
