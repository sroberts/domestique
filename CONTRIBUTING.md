# Contributing

Domestique is a personal project built for one athlete's setup. Bug reports and questions are welcome as issues. For a change bigger than a small fix, open an issue first so we can agree on it before you write code.

## Build and test

You need Go 1.27 and Node with npm.

```sh
make run      # build and serve on :8099 with demo data
make check    # everything CI runs
```

`make check` must pass before a PR is merged. CI runs the same targets on Linux and macOS.

## Flow

1. Branch off `main`.
2. Keep the change focused, with tests for new behaviour.
3. Open a pull request against `main`. Nothing is pushed to `main` directly.

The project has a single maintainer and does not have a separate code of conduct. Be kind and specific.
