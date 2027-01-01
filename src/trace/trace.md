# trace

Shows where the time of a trace file goes: the count and times of each span. The
file uses the Chrome Trace Event Format, such as the one that
[stdx.trace](https://github.com/zmscode/stdx/blob/main/src/trace/trace.md) writes.

```bash
toolsx trace trace.json
toolsx trace trace.json --sort=longest --top=0
```

```text
trace  10.0 ms elapsed · threads: 2 · spans: 3
busy   1.7 of 2 threads are in a span, on average

 self%                  self     total     count      mean       max  span
 88.9%  ████████▉     8.0 ms    8.0 ms         2    4.0 ms    5.0 ms  parse  src/parse.zig:40
 11.1%  █▏            1.0 ms    9.0 ms         1    9.0 ms    9.0 ms  load   src/main.zig:12
```

After the table come the busiest threads, and where the longest span of each of
the first three rows is.

| Option    | What it does                                                         |
| --------- | -------------------------------------------------------------------- |
| `--sort=` | Sorts by `self` (the default), `total`, `count`, `mean` or `longest` |
| `--top=`  | Shows this many rows. The default is 20, and 0 shows all             |

## The columns

| Column  | What it is                                                           |
| ------- | -------------------------------------------------------------------- |
| `self%` | The share of all self time. It is red from 25 % and yellow from 10 % |
| `self`  | The time of the spans without their child spans on the same thread   |
| `total` | The time with a span of this row open, summed over threads           |
| `count` | The number of spans                                                  |
| `mean`  | The mean length of one span                                          |
| `max`   | The longest span                                                     |
| `span`  | The name, and the file and line when the trace tells them            |

Spans with the same name and a different file or line have different rows. A
span inside a span of the same row adds nothing to `total`, so a recursive
function has its time one time. `elapsed` is the time from the start of the first
span to the end of the last one.

## How to act on it

- Start with the red rows. Their own code, or what they wait for, is the cost.
- A large `count` with a small `mean` shows a function to call less often.
- A `max` far above the `mean` shows a rare slow case. Open the trace in
  [Perfetto](https://ui.perfetto.dev/) at the time that the report gives.
- A number of busy threads far below the number of threads, or one busy thread,
  shows work that does not run in parallel.

## What the times mean

A time is elapsed time, not CPU time. A span that waits for other threads, a file
or a lock has a large self time, and its thread counts as busy. The trace cannot
tell waiting from work. For CPU time, use a sampling profiler such as
Instruments, `perf` or `samply`.

## Damaged files

The command reads as much as it can, writes a warning to standard error and
exits with 0.

- A file that is cut off or stops being JSON gives the events before that line.
  The spans that are still open end at the last event of their thread.
- A damaged line in a file of `stdx.trace` loses only its event.
- An event with a missing or wrong field, or a time that goes back on one thread,
  is skipped.
- A start or an end with no partner is skipped.
- A complete event that ends after the span around it is skipped.
- A span inside more than 4096 others is skipped.
- An event with a `ph` that is not `B`, `E`, `X`, `i`, `C` or `M` is skipped.

The command exits with 1 when the file holds no event before the damage, or is
not a trace.

## Speed

A file with 2 million events and 177 MB took 0.2 s and 2.5 MB of memory on an
Apple M6, with the default `safe` build. `stdx.json` reads each line of a file
from `stdx.trace`. Other layouts go to `std.json`, which is slower. Complete
events (`X`) stay in memory until the end of the file.

## Limits

- It does not read async events, such as `b` and `e`.
- It reads at most 65536 threads and 65536 different spans. A name or a path can
  have 65536 bytes.
- It compares no two traces and draws no timeline.
