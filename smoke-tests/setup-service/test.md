# setup-service

`setup.sh` can start a service every test uses and leave it running; `teardown.sh` stops it. The run passes, and the service is gone when smk exits. A service that takes a moment to stop after `teardown.sh` signals it is given that moment. A service `teardown.sh` does not stop does not fail `teardown.sh`, but smk kills it once the run has ended and fails the run.

Run it with `scripts/smoke-tests.sh setup-service`. smk passes it its directory, and `scripts/smoke-tests.sh` passes it the smk under test, through the environment.
