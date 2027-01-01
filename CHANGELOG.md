# Changelog

## [Unreleased]

### Added

- `docs/ideas.md`, the list of ideas.
- `docs --check` and `mutate` check the files of a `tests/` directory that holds
  `tests.zig`, except `_test.zig` files.
- `toolsx callgraph`, which shows who calls what, recursive groups and functions
  that no build compiles. It needs a Zig compiler with `src/callgraph/zig.patch`,
  which `toolsx callgraph --setup` builds. `TOOLSX_ZIG_AIR` can give a different one.
- `toolsx docs --check`, which finds declarations without doc comments. It can run
  in `toolsx check`.
- A command palette, `#tag` lines in doc comments, related declarations and links
  between modules on the docs pages.
- New docs pages in React and Tailwind, from `web/`. `toolsx` holds the built
  files, so a user needs no Bun. They replace the theme on the pages of Zig.
- `toolsx trace <file>`, which shows where the time of a trace file goes, such as
  one from `stdx.trace`: the share, self, total, mean and longest time of each
  span, and how busy each thread was. It reads damaged and cut files as far as
  it can.
- `toolsx bench`, which runs commands many times, shows their times and compares
  them.
- `toolsx`, one command line program for the tools that were in `stdx`: `check`,
  `lint`, `tests`, `mutate` and `docs`. A project needs no change
  to use them.
- `toolsx.zon`, one config file with `.project` for shared facts and a section for
  each tool in `.tools`. It replaces `lint.zon` and `mutate.zon`.
- Settings that apply only when `check` runs `lint` or `mutate`, and `mutate` as an
  optional check.
- `.caught_mutants_percent_min`, which makes `mutate` fail below a score.
- A command works from a subdirectory of a project.
- `lint` checks the format of `zig fmt`, as the rule `formatting`.
- `lint` leaves out `build.zig`, but for its format. `.lint_build_file` adds it.
- `toolsx init`, which makes `toolsx.zon`. It replaces `lint --init` and
  `mutate --init`.
- `-C <dir>` and `--zig=<path>`.
- A clone of `toolsx` builds alone, because the build downloads `stdx` from GitHub.
- Coloured output on a terminal. `NO_COLOR` turns it off, and `CLICOLOR_FORCE`
  keeps it in a pipe.
- `docs` takes the modules of the project when its sources import one by name.
  Before, a module that nothing used was not on the pages.
- `docs` starts again at once on the same port. Before, it could report that the
  port was in use for a short time after a server stopped.
- The docs pages look like a manual page in a terminal, in each theme. They have the
  keys of `less`, find in page, a `:` command line, link labels, marks, history
  an index from A to Z, and a terminal with `ls`, `cd`, `cat`, `grep` and `man`. The terminal is [xterm.js](https://xtermjs.org/), with
  a Nerd Font, and has a prompt with your
  user name and branch, a search of its history, and the help of your fish
  functions. The theme at the start is `0x96f`.
- A reader for the docs, with the command `docs` in the terminal of the first
  page. It shows the `.md` file of a module as a page, and the docs of each name
  beside it.
- The docs pages have a sidebar with a filter, tables for fields and parameters with
  default values, and examples with their explanation.
- A theme list on the docs pages, with moss (dithered dot pictures), light, dark and eleven more themes.

### Fixed

- `mutate` no longer waits without end for a compiler that hangs. The builds of
  the whole project stop after 600 s, and the message names the limit that the
  compiler passed. `--build-timeout` and `.build_timeout_seconds` change the time.

### Changed

Compared with the build steps of `stdx`:

- `tests` also fails when a test never runs. It reads the compile commands of
  `zig build test --verbose`. A project does not call a helper in `build.zig`.
- `mutate` and `docs` find a default root file. They take its modules from the test
  step.
- `check` runs its checks one after the other.
- No loop of `toolsx` is a `while (true)`: each condition shows what ends the loop.
  The `toolsx.zon` of this repository turns on the `unbounded_loops` rule.
