# bench

Measures programs, functions and the build of a project, and compares them with an
earlier commit. It works on macOS and Linux.

```bash
toolsx bench "zig version" "zig env"     # two commands
toolsx bench --functions                 # the bench/*_bench.zig files
toolsx bench --functions --since=main    # against an earlier commit
toolsx bench --build                     # the time and size of a build
```

`toolsx check` does not run `bench`.

## Flags

| Flag                | What it does                                                   |
| ------------------- | -------------------------------------------------------------- |
| `--runs=<n>`        | An exact number of runs (default: until the mean is stable)    |
| `--warmup=<n>`      | Runs before the measured runs                                  |
| `--timeout=<time>`  | Stops a run that takes longer, such as `30s` or `2m`           |
| `--output=<where>`  | `ignore` (default), `pipe` or `inherit`                        |
| `--functions`       | Runs the function benchmarks                                   |
| `--filter=<text>`   | Only the function benchmarks with this text in the name        |
| `--since=<commit>`  | Compares with an earlier commit, such as `main` or `@-`         |
| `--pick`            | Selects that commit from a list of the last 20                 |
| `--build`           | Measures the build                                             |
| `--json=<file>`     | Writes the whole result, with each sample                      |
| `--new=<directory>` | Makes `bench/` there, with a starter file                      |

## Commands

Each command is one argument. No shell reads it, so pipes and variables do not
work. For these, give `sh -c '...'`. A command from the command line runs in your
directory.

Some programs do less work when their output goes to `/dev/null`. With
`--output=pipe`, the output goes through a pipe, and `toolsx` discards it.

Without `--runs`, each command runs at least 10 times. It stops when the 95 %
interval of the mean is within 2 % of the mean. It also stops at 100 runs, or
after 60 s of measured time, and then warns that the mean was not stable.

## Functions

```bash
toolsx bench --new=src/hash
```

This makes `src/hash/bench/hash_bench.zig`. A benchmark is a `pub fn bench*` in
a `*_bench.zig` file of a `bench` directory:

```zig
const std = @import("std");
const Bench = @import("bench").Bench;
const hash = @import("../hash.zig");

/// Optional. Each benchmark of the file runs one time for each size.
pub const sizes = [_]usize{ 1_000, 10_000, 100_000 };

pub fn benchSum(b: *Bench) !void {
    // The setup before the loop is not timed.
    const bytes = try b.gpa.alloc(u8, b.size);
    defer b.gpa.free(bytes);
    @memset(bytes, 'a');

    while (b.loop()) b.keep(hash.sum(bytes));
}
```

There is no `main`, no list and no change to `build.zig`. The harness is
`stdx.bench`. A file can import the files of its project, the modules that the
root module imports, and the project by its package name. Each module is built
with `-O fast`.

The report shows the time of one iteration, the allocations, the rate when you
call `b.setIterationBytes`, and with 3 sizes or more, how the time grows with the
size.

An editor does not find `@import("bench")` by itself. For completion, add the
module `bench` of `stdx` in `build.zig`.

## Compare with an earlier commit

`--since` and `--pick` work with git and jj. They copy the files of the commit to
`.zig-cache/toolsx/bench/trees/`, and change no branch or workspace.

- For commands, `.build_command` runs in the copy and in your files. Then both
  run in turns.
- For functions, both sides run your current benchmark files.

The report gives the ratio of the means, its 95 % range and a verdict: faster,
slower or within the noise.

## Build

`--build` runs `.build_command` with an empty local cache, then again with no
change. It shows both times and the size of each program in `zig-out/bin`. It
uses its own cache and output directories, so yours stay. The global cache stays
too.

## Report and warnings

For each benchmark: the mean and the deviation, the median, the range, the
processor time, the largest memory and, on a terminal, a chart of the spread.

| Warning    | Meaning                                                   |
| ---------- | --------------------------------------------------------- |
| outliers   | Some samples are far from the others. None is removed.    |
| first run  | The first run is much slower. Try `--warmup=1`.           |
| deviation  | It is more than 10 % of the mean.                         |
| not stable | A limit stopped the runs before the mean was stable.      |

A benchmark that fails does not stop the others, and `toolsx bench` exits with 1.

## Progress

One line shows the phase, the benchmark, the run, the time so far and about how
long is left. It says when a run is slow: more than 10 s and three times the usual
time. In a pipe, it writes a line for each phase, then one each 10 s.

## History

Each run adds one line of JSON to `.zig-cache/toolsx/bench/history.jsonl`, with
the commit, the computer and the summaries. A warning tells when the computer or
the compiler changed. A clean of the cache removes the file.

## Config file

`.tools.bench` of `toolsx.zon` holds the settings, and the benchmarks that run
when you give no command. These run in the root of the project, after
`.build_command`.

```zig
.bench = .{
    // null runs until the mean is stable.
    .runs = null,
    .warmup_runs = 0,
    // Run the benchmarks in turns, not one after the other.
    .alternate_runs = true,
    .timeout_seconds = null,
    .build_command = .{ "zig", "build" },
    // null writes no history.
    .history_path = ".zig-cache/toolsx/bench/history.jsonl",
    .benchmarks = .{
        .{ .name = "help", .argv = .{ "zig", "help" } },
    },
},
```

A flag replaces the setting of the file. A program that was just built, for
`--since` or for these benchmarks, gets one warmup run, because macOS is slow at
the first run of a new program.

## Limits

- The function benchmarks run `zig build <test step>` first, to learn the modules.
- A copy of an old commit uses the packages of your current files for functions.
  A dependency with a path outside the project does not work in a copy.
- The processor time and the memory are of programs, not of functions.
- A panic in one function benchmark fails that benchmark only.
