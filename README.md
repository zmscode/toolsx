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

| Command         | What it does                                                                       |
| --------------- | ---------------------------------------------------------------------------------- |
| `toolsx check`  | Runs `lint` and `tests`                                                            |
| `toolsx lint`   | Checks the source against the [lint rules](src/lint/lint.md)                       |
| `toolsx tests`  | Runs the tests, and fails when a [test never runs](src/tests/tests.md) |
| `toolsx mutate` | Runs [mutation tests](src/mutate/mutate.md)                                        |
| `toolsx docs`   | [Builds the API pages](src/docs/docs.md), serves them and opens them. `--check` finds missing doc comments |
| `toolsx bench`  | [Measures](src/bench/bench.md) programs, functions and the build, and compares     |
| `toolsx trace`  | [Shows the time of each span](src/trace/trace.md) of a trace file                  |
| `toolsx callgraph` | [Shows who calls what](src/callgraph/callgraph.md), recursion and unused functions |
| `toolsx init`   | Makes [`toolsx.zon`](#toolsxzon)                                                   |

`toolsx <command> --help` shows the options of a command. A value follows its flag
with `=`, as in `--jobs=4`.

For fish completions, run:

```bash
toolsx --completions=fish > ~/.config/fish/completions/toolsx.fish
```

On a terminal, `toolsx` colours its output. `NO_COLOR=1` turns colour off, and
`CLICOLOR_FORCE=1` keeps it in a pipe or a file.

## The project

`toolsx` works on the project of the current directory, or of the nearest one above
it with a `build.zig` or a `build.zig.zon`. Without one, it works on the current
directory. A path that you give is relative to where you are.

| Command  | What it needs                       |
| -------- | ----------------------------------- |
| `lint`   | Nothing                             |
| `tests`  | A `build.zig` with a `test` step    |
| `mutate` | A root file, such as `src/root.zig` |
| `docs`   | A root file                         |
| `bench`  | Nothing                             |
| `trace`  | A trace file                        |
| `callgraph` | A patched Zig compiler, which [`callgraph --setup`](src/callgraph/callgraph.md#the-compiler) builds |
| `init`   | A `build.zig` and a `build.zig.zon` |

- `check` skips `tests` when there is no `build.zig`. It fails when you name `tests`.
- For a test step with a different name, add `--step=<name>`.
- Arguments after `--` go to `zig build`: `toolsx check -- -Dfoo=bar`.
- The tools check the `.paths` of `build.zig.zon`, not each file in the directory.
  `lint` checks only the format of `build.zig`, unless
  `.tools.lint.lint_build_file` is `true`.
- The work files are in `.zig-cache/` of the project.

## toolsx.zon

One file holds the settings. A project needs it only to change a default.
`toolsx init` makes it, with each setting.

```zig
.{
    .project = .{ .test_step_name = "test" },
    .tools = .{
        .check = .{
            .tools_to_run_in_order = .{ .lint, .tests, .mutate },
            .settings_when_run_by_check = .{
                .mutate = .{ .override = .{ .only_lines_changed_since_git_ref = "main" } },
            },
        },
        .mutate = .{ .parallel_process_count = 8 },
    },
}
```

`.project` holds the facts that more than one tool reads:

| Setting             | What it is                                |
| ------------------- | ----------------------------------------- |
| `.root_source_file` | The root file for `mutate` and `docs`     |
| `.test_step_name`   | The `zig build` step that runs the tests  |
| `.excluded_paths`   | Files and directories that no tool checks |

No tool checks `.zig-cache`, `zig-out`, `zig-pkg` or `vendor`. `.excluded_paths`
adds to this list.

`.tools` holds a section for each tool: `.check`, `.lint` (see the
[rules](src/lint/lint.md#config-file)), `.mutate` (see the
[mutation settings](src/mutate/mutate.md#config-file)), `.docs` and `.bench` (see
[bench](src/bench/bench.md#config-file)), `.callgraph` (see
[callgraph](src/callgraph/callgraph.md#config-file)) and `.trace` (see
[trace](src/trace/trace.md#json-and-zon-output)).

In `check`, `lint` and `mutate` use their own section, which is
`.same_as_standalone`. An `.override` replaces only the settings that it gives.
`toolsx check` does not run `mutate` or `docs` unless you list them. A surviving mutant fails
`mutate` only with `.caught_mutants_percent_min`.

A misspelled name is an error. To run some checks one time, give their names:
`toolsx check lint tests`. A check that is listed twice runs once.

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
