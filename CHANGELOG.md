# Changelog

## [Unreleased]

### Added

- `docs/ideas.md`, the list of ideas.
- `toolsx`, one command line program for the tools that were in `stdx`: `check`,
  `fmt-check`, `lint`, `unrun-tests`, `mutate` and `docs`. A project needs no change
  to use them.
- `toolsx.zon`, one config file with `.project` for shared facts and a section for
  each tool in `.tools`. It replaces `lint.zon` and `mutate.zon`.
- Settings that apply only when `check` runs `lint` or `mutate`, and `mutate` as an
  optional check.
- `.caught_mutants_percent_min`, which makes `mutate` fail below a score.
- A command stops with a message in a directory without `build.zig` and
  `build.zig.zon`.
- `toolsx init`, which makes `toolsx.zon`. It replaces `lint --init` and
  `mutate --init`.
- `-C <dir>` and `--zig=<path>`.
- A clone of `toolsx` builds alone, because the build downloads `stdx` from GitHub.
- Coloured output on a terminal. `NO_COLOR` turns it off, and `CLICOLOR_FORCE`
  keeps it in a pipe.
- A new layout for the docs pages, with Phosphor icons: a top bar with search and
  a theme list, an icon for each module, the kind and source line of each page,
  copy buttons, an "On this page" list and cards on module overviews.
- Nine more themes for the docs pages.

### Changed

Compared with the build steps of `stdx`:

- `unrun-tests` reads the compile commands of `zig build test --verbose`. A project
  does not call a helper in `build.zig`.
- `mutate` and `docs` find a default root file. They take its modules from the test
  step.
- `check` runs its checks one after the other.
