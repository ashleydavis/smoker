# smk's source

The Zig source of `smk`, smoker's command, which runs a project's smoke tests: the shell scripts in its `smoke-tests/` directory. The source is grouped by what each part does. Each module has its unit tests in a `.test.zig` file beside it.

- `main.zig` is the entry point. It carries out one command line from start to end: it reads the settings, runs the phases and prints the report.
- `config/` reads what the person asked for: the command line, the environment, `smoke.toml`, where the suite is, which tests it holds and which of them the selection picks.
- `run/` runs the suite: the lanes and what each job does next, the loop that starts jobs and watches them, the time between a job's exit and its result, the run's directories and environments, the run's own process and the handling of stop signals.
- `processes/` works with the operating system's processes: starting a job in a process group, or on Windows in a job object, copying its output, collecting exited processes, and finding and killing the processes a job left running.
- `output/` writes what smk prints: the views of running tests, result lines, the failure details, the result lists, and standard output that survives a closed pipe.

`zig build test` runs every module's tests, which `main.zig` gathers.
