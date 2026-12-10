# install-kcov.sh

Builds [kcov](https://github.com/SimonKagstrom/kcov) from its source release and installs it, so `scripts/coverage.sh` can run on an Ubuntu CI runner, which has no kcov package.

```
scripts/install-kcov.sh install
```

| Argument | Required | What it does |
| --- | --- | --- |
| `install` | Yes | Builds and installs kcov. |

It installs kcov's build dependencies with `apt-get`, downloads the kcov release `coverage.sh` was written against into `tmp/kcov-build/`, builds it with CMake and installs it with `sudo`. It prints where kcov was installed. The Test Linux x64 workflow runs it before measuring coverage.
