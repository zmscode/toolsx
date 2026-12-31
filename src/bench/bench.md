# bench

Runs programs many times and shows how long they take. It works on macOS and
Linux.

```bash
toolsx bench "zig version" "zig env"
```

Each command is one argument. No shell reads it, so pipes and variables do not
work. For these, give `sh -c '...'`. A command from the command line runs in your
directory. `toolsx check` does not run `bench`.

## Flags

| Flag               | What it does                                         |
| ------------------ | ---------------------------------------------------- |
| `--runs=<n>`       | Measured runs of each command (default 10)           |
| `--warmup=<n>`     | Runs before the measured runs (default 0)            |
| `--timeout=<time>` | Stops a run that takes longer, such as `30s` or `2m` |
| `--output=inherit` | Shows the output of the programs (default `ignore`)  |

## Config file

`.tools.bench` of `toolsx.zon` holds the settings, and the benchmarks that run
when you give no command. Each of these runs in the root of the project.

```zig
.bench = .{
    .runs = 20,
    .warmup_runs = 1,
    .alternate_runs = true,
    .timeout_seconds = 60,
    .benchmarks = .{
        .{ .name = "help", .argv = .{ "zig", "help" } },
    },
},
```

With `.alternate_runs`, each round runs each benchmark once, in a random order.
Heat and background work then affect all of them in the same way. With `false`,
all runs of one benchmark are done before the next.

A flag replaces the setting of the file.

## The report

For each benchmark: the mean and the deviation, the median, the range, the
largest memory and, on a terminal, a chart of the spread. With two or more, it
shows how many times faster the fastest one is.

| Warning   | Meaning                                               |
| --------- | ----------------------------------------------------- |
| outliers  | Some runs are far from the others. No run is removed. |
| first run | The first run is much slower. Try `--warmup=1`.       |
| deviation | It is more than 10 % of the mean.                     |

A benchmark that fails does not run again, and `toolsx bench` exits with 1.

## Progress

On a terminal, one line shows the benchmark, the run, the time so far and about
how long is left. It says when a run is slow: more than 10 s and three times the
usual time. In a pipe, it writes a line each 10 s.

## Limits

- With a timeout, Ctrl+C may not stop the program that runs.
- The ratio has no uncertainty, so a small difference can be noise.
- The number of runs does not depend on how stable the times are.
