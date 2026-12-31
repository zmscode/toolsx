# toolsx

Checks and test tools for Zig 0.17.1 projects, in one command line program. A
project needs no change to use them.

## Install

You need Zig 0.17.1. In a clone of this repository, run:

```bash
zig build -p ~/.local
```

This puts `toolsx` in `~/.local/bin`. The build downloads
[stdx](https://github.com/zmscode/stdx).

## Use

Run it in the directory of a project, or add `-C <dir>`.

```bash
toolsx check
```

| Command              | What it does                                                   |
| -------------------- | -------------------------------------------------------------- |
| `toolsx check`       | Runs `fmt-check`, `lint`, `test` and `unrun-tests`             |
| `toolsx fmt-check`   | Fails when a file does not have the format of `zig fmt`        |
| `toolsx lint`        | Checks the source against the [lint rules](src/lint/lint.md)   |
| `toolsx unrun-tests` | Fails when a [test never runs](src/unrun_tests/unrun_tests.md) |
| `toolsx mutate`      | Runs [mutation tests](src/mutate/mutate.md)                    |
| `toolsx docs`        | Builds the API pages, serves them and opens them               |
| `toolsx init`        | Makes [`toolsx.zon`](#toolsxzon)                               |

`toolsx <command> --help` shows the options of a command.

On a terminal, `toolsx` colours its output. `NO_COLOR=1` turns colour off, and
`CLICOLOR_FORCE=1` keeps it in a pipe or a file.

## The project

- `test` and `unrun-tests` need a `build.zig` with a `test` step. For a step with a
  different name, add `--step=<name>`.
- Arguments after `--` go to `zig build`: `toolsx check -- -Dfoo=bar`.
- The tools check the `.paths` of `build.zig.zon`. Without that file, they check the
  directory.
- The work files are in `.zig-cache/` of the project.

## toolsx.zon

One file holds the settings, with a section for each tool. A project needs it only
to change a default. `toolsx init` makes it, with each setting.

```zig
.{
    .test_step = "test",
    .check = .{ .run = .{ .@"fmt-check", .lint, .@"test" } },
    .lint = .{ .include = .{"src"} },
    .mutate = .{ .jobs = 4 },
}
```

| Setting      | What it does                                                  |
| ------------ | ------------------------------------------------------------- |
| `.test_step` | The `zig build` step that runs the tests                      |
| `.check`     | `.run` lists the checks of `toolsx check`                     |
| `.lint`      | The paths and [rules](src/lint/lint.md#config-file)           |
| `.mutate`    | The [settings of a mutation run](src/mutate/mutate.md#config-file) |

A misspelled name is an error. To run some checks one time, give their names:
`toolsx check lint test`.

## Work on toolsx

```bash
zig build test
```

To check `toolsx` with itself:

```bash
zig build run -- check
```

To build with your local copy of `stdx`:

```bash
zig build --fork=../stdx
```

To take a newer `stdx` from GitHub, give its commit:

```bash
zig fetch --save=stdx git+https://github.com/zmscode/stdx#<commit>
```
