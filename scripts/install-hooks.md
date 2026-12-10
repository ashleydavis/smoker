# install-hooks.sh

Links `.githooks/pre-commit` into the clone's own hooks directory, so every commit first runs `scripts/test-everything.sh run` and is refused when a check fails. Git keeps a clone's hooks directory out of version control, so every clone runs this once.

```
scripts/install-hooks.sh install
```

It makes a symbolic link and leaves git's configuration unchanged. Skip the hook for one commit with `git commit --no-verify`.
