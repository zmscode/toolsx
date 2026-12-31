# Plan: `toolsx bench`

Status: draft, 2027-01-01. Built: commands with `--runs`, `--warmup`,
`--timeout`, `--output=ignore|inherit`, `.tools.bench`, progress and the report
([bench.md](../src/bench/bench.md)). All other parts are not built. The source is the "benchmark" section
of [ideas.md](ideas.md).

## Goals

- Measure whole programs and single functions.
- Need little setup and little code from the project.
- Say how sure each result is, and flag results to doubt.
- Always show what it does and how long it takes.
- Keep the measurement apart from the display, so that a TUI can use it later.

`toolsx check` does not run `bench`. A limit on time in `check` is parked.

## Command line

```text
usage: toolsx bench [flags] ["command"...]

  --runs=<n>          an exact number of runs (default: until the result is stable)
  --warmup=<n>        runs before the measured runs (default 0)
  --timeout=<seconds> stop a run that takes longer
  --functions         run the benchmarks in *_bench.zig files
  --filter=<text>     only the benchmarks with this text in the name
  --since=<revision>  compare with an earlier commit
  --pick              choose that commit from a list
  --build             measure the build of the project
  --output=<where>    ignore (default), pipe or inherit
  --new=<directory>   make bench/ there, with a starter file
  --json=<file>       write the whole result to a file
```

- Each command is one argument. `stdx.shell.split` makes its words. No shell runs
  it. For pipes and variables, give `sh -c '...'`.
- With no command and no `--functions` or `--build`, it runs the benchmarks of
  `toolsx.zon`.
- A command from the command line runs where the user is. A command from
  `toolsx.zon` runs in the root of the project.
- A command that fails stops its benchmark. Other benchmarks continue. The exit
  code is then 1. Wrong flags give 2.
- The report goes to standard output. Progress goes to standard error.

## Progress

A run must never look stuck without a reason. On a terminal, one line at the
bottom changes about ten times each second:

```text
⠹ measure  lint  run 14  00:21 elapsed  about 00:09 left
```

- Each phase has a name: list, export, build, compile, warmup, measure.
- The line shows the time of the phase, and the time of the current run when that
  run is long.
- A run that takes more than 10 s and more than three times the median gets a
  message with its time. It continues until `--timeout`, if there is one.
- Without a terminal, it writes one line at the start of each phase, then one
  line every 10 s.
- With `--output=inherit`, there is no changing line, because the program writes
  to the same terminal.
- The report ends with the time of each phase and the total.

A second task draws the line while `stdx.os.run` waits. `stdx.Io.Terminal` has the
spinner and the progress bar.

## How it measures

### Order

Warmup runs come first. Then the measurement goes in rounds. Each round runs each
benchmark one time, in a random order. Heat and background work then affect all
of them in the same way. The log holds the seed of the order. With
`.alternate_runs = false`, all runs of one benchmark are done before the next.

### Number of runs

Without `--runs`, each benchmark runs at least 10 times. It stops when the 95 %
interval of the mean is within 2 % of the mean. It also stops at 100 runs, or
after 60 s of measured time. The report says which limit stopped it.

### Warnings

A warning never removes a sample. The report and the log both hold it.

| Warning          | Condition                                                        |
| ---------------- | ---------------------------------------------------------------- |
| outliers         | samples further than 1.5 quartile distances from the middle half |
| slow first run   | the first sample is a high outlier. Try `--warmup`               |
| wide spread      | the deviation is more than 10 % of the mean                      |
| not stable       | a limit stopped the runs before the 2 % target                   |
| within the noise | two results cannot be told apart                                 |
| changed machine  | an earlier result is from a different computer or compiler       |

## Report

For each benchmark: mean and deviation, median, smallest, largest, CPU time,
largest memory, number of runs and warnings. On a terminal it also shows a small
histogram, so that two groups of results do not hide behind one mean.

With two or more, it shows each one relative to the fastest, with the uncertainty
of the ratio.

## Function benchmarks

We write our own harness, in `stdx.bench`. This is all that a project writes:

```zig
// src/hash/bench/hash_bench.zig
const std = @import("std");
const Bench = @import("bench").Bench;

/// Optional. Each benchmark of the file runs one time for each size.
pub const sizes = [_]usize{ 1_000, 10_000, 100_000 };

pub fn benchWyhash(b: *Bench) !void {
    // The setup before the loop is not timed.
    const bytes = try b.gpa.alloc(u8, b.size);
    defer b.gpa.free(bytes);
    @memset(bytes, 'a');

    while (b.loop()) b.keep(std.hash.Wyhash.hash(0, bytes));
}
```

- No `main`, no list of benchmarks and no change to `build.zig`.
- Benchmark files are in a `bench/` directory beside their module, as tests are
  in `tests/`. `toolsx bench --new=src/hash` makes `src/hash/bench/` with a
  starter file, and does not replace a file.
- `toolsx` finds each `bench/*_bench.zig` file and each `pub fn bench*` in it.
- The timer starts at the first `loop` and stops when `loop` returns false.
- The harness chooses the number of iterations, so that a sample is long enough
  for the clock. It reads the clock for each sample, not for each iteration.
- `b.gpa` counts allocations and bytes, with no extra call.
- `b.keep` stops the compiler from removing the work.

### How toolsx runs them

1. It writes a `main` that finds the functions at compile time.
2. It takes the modules of the project from the test compile, as `mutate` does.
3. It compiles with `-O fast`, for each module. It supplies the module `bench`.
4. It starts the program one time for each benchmark and size. Each one is then
   alone, can have a timeout and shows its own progress.
5. The program writes its samples to a file that `toolsx` names, so output of the
   benchmark cannot damage them.

An editor does not find `@import("bench")` by itself. A project can add the module
in `build.zig` to get completion. `mutate` must skip `*_bench.zig` files.

### Growth

With `sizes`, the report fits a line through the logarithms of size and time. It
says, for example, that time grows as size to the power 1.02. A power near 1 is
linear, and near 2 is quadratic.

## Compare with an earlier commit

```bash
toolsx bench --pick
toolsx bench --since=main
```

`--pick` shows the last 20 commits, with the short id, date and first line of the
message. The user types a number. Without a terminal, it is an error. A TUI can
show the same list later.

1. Find the version control. A `.jj` directory means jj, even when there is also
   a git repository.
2. Copy the files of the commit to `.zig-cache/toolsx/bench/trees/<id>`. This
   reads the git repository and changes no branch, worktree or jj workspace.
3. Copy the current `*_bench.zig` files over it, so that both sides run the same
   benchmarks.
4. Build both sides with the same command.
5. Measure them in the same rounds, then say faster, slower or within the noise.

Limits: a dependency with a path outside the project does not work in the copy.
A benchmark that does not compile with the old code is reported and skipped.

## Build measurement

`--build` records three things:

- the time of a build with an empty local cache
- the time of a second build with no change
- the size of each installed program

It uses its own cache and output directories in `.zig-cache/toolsx/bench/`, so the
cache of the user stays. The global cache stays too, so an empty local cache is
not a first build on a new computer. It never passes `-fincremental` or
`-fno-llvm`.

## Log and history

`--json` writes one object: format version, time, operating system, CPU, Zig
version, commit id, whether files were changed, seed, phase times, and for each
benchmark its samples, summary and warnings.

Each run also adds one line with the summaries to
`.zig-cache/toolsx/bench/history.jsonl`. `.history_path` changes the place. A
clean of the cache removes the default file.

## Settings

All settings are in `.tools.bench` of `toolsx.zon`.

```zig
.bench = .{
    // null runs until the result is stable.
    .runs = null,
    .warmup_runs = 0,
    // Run the benchmarks in turns, not one after the other.
    .alternate_runs = true,
    .timeout_seconds = null,
    // The command that makes the programs, for --since and before a run.
    .build_command = .{ "zig", "build" },
    .history_path = ".zig-cache/toolsx/bench/history.jsonl",
    .benchmarks = .{
        .{ .name = "lint", .argv = .{ "zig-out/bin/toolsx", "lint" } },
    },
},
```

## Design of the code

The core sends events and draws nothing. The plain terminal output is one reader
of the events. A TUI is a second one later.

```zig
/// What to measure.
const Target = union(enum) {
    command: struct { argv: []const []const u8, directory: []const u8 },
    function: struct { program: []const u8, name: []const u8, size: usize },
};

/// What happened. The display and the log read these.
const Event = union(enum) {
    phase_started: Phase,
    sample_taken: struct { benchmark_index: u32, sample: Sample },
    warning_found: Warning,
    finished: Result,
};
```

| File                      | Contents                                    |
| ------------------------- | ------------------------------------------- |
| `src/bench/bench.zig`     | rounds, stop rule and events                |
| `src/bench/functions.zig` | find, compile and start function benchmarks |
| `src/bench/revisions.zig` | `--since` and `--pick`                      |
| `src/bench/build.zig`     | `--build`                                   |
| `src/bench/progress.zig`  | the changing line                           |
| `src/bench/report.zig`    | warnings, ratios and text, no system calls  |
| `src/bench/log.zig`       | JSON and history                            |
| `src/bench/config.zig`    | the `.tools.bench` types                    |
| `src/bench/bench.md`      | how to use it                               |
| `src/bench/tests/`        | tests                                       |

Also: `src/main.zig`, `src/commands.zig`, `src/config.zig`, `README.md`, and
`src/tests/config_test.zig`, which uses `.bench` as an unknown name today.

## What `stdx` must add first

| Need                                      | Where         |
| ----------------------------------------- | ------------- |
| CPU time of a program                     | `stdx.os.run` |
| Read output and discard it                | `stdx.os.run` |
| Ctrl+C reaches a program that has a limit | `stdx.os.run` |
| Compare two sets of times, and intervals  | `stdx.math`   |
| The harness                               | `stdx.bench`  |
| List commits and copy the files of one    | `stdx.vcs`    |

`stdx` already has `SampleSummary`, `LinearFit`, `CountingAllocator`, command
splitting, the spinner, the progress bar and the sparkline. The pin of `toolsx`
(`ff1e50b`) must move to get them. `stdx.os.run` supports macOS and Linux only,
and `bench` does not compile it for other systems. The Windows build of `toolsx`
already fails in `mutate`.

## Steps

Each step ends with `zig build test && zig build run -- check`.

1. **`stdx`**: the table above. Then take the new commit here.
2. **Commands**: measure one command, with progress, timeout and report.
3. **Comparison**: several commands, rounds, stop rule, warnings and histogram.
4. **Log and settings**: `--json`, history and `.tools.bench`.
5. **Functions**: first prove that one file compiles and runs with the modules of
   a project. Then the command and the growth fit.
6. **Commits**: `--since` and `--pick`.
7. **Build**: `--build`.

## Later

- The TUI.
- Instruction counts. Linux has them. macOS needs a test first.
- A limit on time in `toolsx check`.
- CSV and Markdown output, parameter scans for commands, and `--prepare`.
