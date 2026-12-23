# list-command

`smk list` prints the selected tests in suite order, with a blank line between them, each with the description from its `test.toml` indented under its name, over as many lines as the description has. A test without a `test.toml` is listed by its name alone, and a selection after `list` narrows the list. A `test.toml` with a field smk does not know stops smk with exit code 2 and the test's name. `smk -- list` runs a test called `list` rather than listing.

Run it with `scripts/smoke-tests.sh list-command`.
