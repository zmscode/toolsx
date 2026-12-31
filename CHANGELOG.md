# Changelog

## [Unreleased]

### Added

- `toolsx`, one command line program for the tools that were in `stdx`: `check`,
  `fmt-check`, `lint`, `unrun-tests`, `mutate` and `docs`. A project needs no change
  to use them.
- `toolsx.zon`, which sets the checks of `toolsx check`.
- `-C <dir>` and `--zig=<path>`.
- A clone of `toolsx` builds alone, because the build downloads `stdx` from GitHub.
- Coloured output on a terminal. `NO_COLOR` turns it off, and `CLICOLOR_FORCE`
  keeps it in a pipe.

### Changed

Compared with the build steps of `stdx`:

- `unrun-tests` reads the compile commands of `zig build test --verbose`. A project
  does not call a helper in `build.zig`.
- `mutate` and `docs` find a default root file. They take its modules from the test
  step.
- `check` runs its checks one after the other.
