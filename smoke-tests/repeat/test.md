# repeat

--repeat starts copies of each test at the same time, each in its own directory with its own SMK_RUN_ID, even with fewer lanes than copies. A test that writes to a fixed shared path collides with its own copy, which is what --repeat is for.

Run it with `scripts/smoke-tests.sh repeat`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
