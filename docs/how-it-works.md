# How smoker works

`smk` is smoker's command: it runs a project's smoke tests, each a shell script in a directory of its own, several at a time. This explains what happens between typing `smk` and getting a result. It covers the ideas, not the code.

## Before anything runs

smk reads its command line, finds the suite by walking up from the working directory to the nearest `smoke-tests/smoke.toml`, reads the settings and lists the tests: every directory in the suite holding a `test.sh`. It picks the tests the selection names, and settles the lane count, the timeouts and how output is shown, taking the command line first, then the environment, then `smoke.toml`. Any mistake found here stops smk before a single process starts, with a sentence naming the problem.

## The run's process and directory

On Linux smk starts a second process to carry out the run and waits for it. That process has the system make it the parent of every process the tests leave behind when their own parents exit, so a process that escapes its test is still found. The first process passes on Ctrl-C and the other stop signals, and if it is killed outright the system signals the run's process to stop the run. macOS has no such facility, so there smk runs the suite in one process and finds escaped processes by their environment alone.

Windows has no process groups or signals. There smk puts each test in a job object, a set of processes that every process the test starts joins and cannot leave, and puts every test's job object inside one for the whole run. smk counts the processes still in a test's job object to find what it left running, and ends them all at once to stop it. Windows closes the run's job object when smk exits, however it exits, which ends every process the run started.

The run gets a directory of its own under the system's temporary directory, named after the start time and a random suffix, so two runs never share files. `setup.sh` writes into it; each test gets a fresh, empty directory inside it.

## Lanes

A lane is a slot for one running test. smk runs each phase with one loop, the lane runner, with no threads: on each pass it collects tests that have exited, moves finished tests through their cleanup, starts waiting tests in free lanes, sends signals to tests past their timeout, and then waits a moment for output. Starting tests in name order, it fills every lane and starts the next test as soon as one is free.

`--repeat` starts several copies of each test at the same moment, so two copies of a test that use the same file, port or resource collide and fail, which shows an isolation problem early.

## A test's life

A test starts as `bash test.sh` in a process group of its own, in its own directory, with an environment built from smk's own, the suite's `env` settings and the `SMK_` variables. Its standard output and standard error both go into one pipe that smk reads. Everything read goes to the test's `output.log` and to the view on the screen.

When the test's main process exits, the test does not end at once. A test that stopped a background process as it exited gives that process half a second to finish, while smk keeps copying the test's output and running the other tests; smk looks for processes the test left behind, in its process group and anywhere else with the test's directory in their environment. On Linux it first checks whether it has any child it does not know, since every escaped process becomes its child; with none, the test left no process behind and the full look through every process is skipped, which keeps a quick test quick. A process still there after the grace period fails the test and is killed. A process smk may not signal, such as one started through `sudo`, still fails the test, and the log notes that smk could not kill it. Then smk copies the rest of the output still in the pipe, for at most two seconds, so a process still holding the pipe open cannot hold up the run, and records the result. The log notes when smk stopped copying early.

A test past its timeout gets SIGTERM, with its escaped processes, and SIGKILL 10 seconds later if it is still running. On Windows, which has no SIGTERM, smk ends its job object at once. All of this happens inside the one loop, so a slow cleanup in one lane never holds up the others.

## setup and teardown

`setup.sh` runs before the first test and `teardown.sh` after the last, in the suite directory. They may leave a service running between them. `teardown.sh` runs whatever happened before it: after a failure, a timeout, Ctrl-C or an error inside smk. smk checks only tests for leftover processes as they end, and deals with what `setup.sh` and `teardown.sh` leave at the end of the run. After `teardown.sh`, smk gives what the run left running half a second to end, so a service `teardown.sh` stopped can finish exiting. Then it kills the rest: any process with the run's `SMK_RUN_DIR` in its environment, such as a service `teardown.sh` did not stop, and on Linux any process left to the run's process. Finding one fails the run. A child smk already had when it started, and any process that child starts, belongs to whoever started smk, so smk leaves it alone.

## Stopping

Ctrl-C, SIGTERM, SIGHUP and SIGQUIT all stop a run the same way: no new test starts, the running tests get SIGTERM and then SIGKILL, `teardown.sh` runs to the end, and smk reports what it has and exits with 130. If smk cannot write its own output, for example because it is piped into `head`, it stops the run the same way and exits with 1. A signal smk was started with ignored stays ignored, so `nohup smk` keeps running when the terminal closes. On Windows, Ctrl-C and Ctrl-Break stop a run this way, and each test runs with a console of its own that no one sees, so neither reaches the tests. When smk's console window closes, Windows ends smk within seconds, and every process the run started ends with it.

## What is shown while tests run

Every piece of output a test writes passes through the view on its way from the pipe. The lanes view keeps the latest output of each lane and, on a terminal, redraws a block per lane at the bottom of the screen a few times a second, moving the cursor back over the old blocks and printing each result line above them. Lines are cleaned of colour codes and cut to the screen's width so the redraw stays in place. Away from a terminal the screen cannot be redrawn, so each test's last lines are printed under its result line instead. The full view prints each line as it ends, with the lane and test in front, holding back a line until its end arrives so two tests' lines never mix.

## The report

When every phase has finished, smk prints a part for each job that did not pass: its result, the directory it ran in, a listing of its temporary directory and its logs, cut to their last part when they are very long. Then it lists the passed and failed tests, prints the counts and a command that reruns the failures one at a time. It deletes the test runner directory when every job passed, including read-only directories a test left, and otherwise keeps the directories of the failed tests for you to look at. A directory smk cannot delete is reported, and the exit code stays what the tests decided.

## Speed

smk's own work for each test is small next to starting bash: a fraction of a millisecond of CPU. The pieces that cost the most, looking through every process on the machine and waiting for a test that has exited to be collected, are skipped or kept short in the common case. [Performance](performance.md) gives measured numbers.
