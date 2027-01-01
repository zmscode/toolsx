# trace

Shows where the time of a trace file goes: the count and times of each span. It
also shows the values of each counter. The
file uses the Chrome Trace Event Format, such as the one that
[stdx.trace](https://github.com/zmscode/stdx/blob/main/src/trace/trace.md) writes.

```bash
toolsx trace trace.json
toolsx trace trace.json --sort=longest --top=0
```

```text
╭─ toolsx trace ───────────────────────────────────────────────────────────────╮
│ 158.7 ms elapsed   threads: 4   spans: 181                                   │
│ 3.8 of 4 threads are in a span, on average                                   │
╰──────────────────────────────────────────────────────────────────────────────╯

─ spans ────────────────────────────────────────────────────────────────────────
 self%                    self     total     count      mean       max  span
 66.6%  ███████▉····  404.4 ms  404.4 ms        60    6.7 ms   18.7 ms  sort              trace.zig:75
 26.2%  ███▏········  158.7 ms  158.7 ms         1  158.7 ms  158.7 ms  sort all batches  trace.zig:37
  7.2%  ▊···········   43.6 ms   43.6 ms        60  726.4 µs    2.7 ms  fill              trace.zig:69
  0.0%  ············  142.6 µs  448.1 ms        60    7.5 ms   21.5 ms  batch             trace.zig:57

─ hot paths, by share of all time in spans ─────────────────────────────────────
total%  self%      total  path
 73.8%   0.0%  448.1 ms  batch  trace.zig:57
 66.6%  66.6%  404.4 ms  ├─ sort  trace.zig:75
  7.2%   7.2%   43.6 ms  └─ fill  trace.zig:69
 26.2%  26.2%  158.7 ms  sort all batches  trace.zig:37

─ threads, by time in a span ───────────────────────────────────────────────────
100.0%  ████████████████████████  158.7 ms  thread 9641600
 99.9%  ███████████████████████▉  158.6 ms  thread 9641619
 95.1%  ██████████████████████▊·  150.9 ms  thread 9641617
 87.4%  ████████████████████▉···  138.7 ms  thread 9641618

─ longest spans of the top rows, to find in a viewer ───────────────────────────
sort               18.7 ms  at +2.8 ms, thread 9641619
sort all batches  158.7 ms  at +0 ns, thread 9641600
fill                2.7 ms  at +133.1 µs, thread 9641618

Times are elapsed time, not CPU time. Self time includes the time that a span waits.
```

From the top: the totals, one row for each span, the hot paths, the counters, the
busiest threads, and where the longest span of each of the first three rows is.

In a terminal the report has colour. Red and yellow mark the spans with a large
share of the time. A magenta `max` is at least 4 times the `mean`. The bar of a
thread is green from 75 %, yellow from 40 %, and red below. A pipe and `NO_COLOR`
give plain text.

| Option    | What it does                                                         |
| --------- | -------------------------------------------------------------------- |
| `--sort=` | Sorts by `self` (the default), `total`, `count`, `mean` or `longest` |
| `--top=`  | Shows this many rows and counters. The default is 20, and 0 shows all |
| `--hide-below=` | Hides the paths below this share, in percent. The default is 1   |
| `--format=` | `text` (the default), `json` or `zon`                          |

## JSON and ZON output

For a program, ask for the totals as data:

```bash
toolsx trace trace.json --format=zon > summary.zon
toolsx trace trace.json --format=json > summary.json
```

To make one of them the default of a project, set it in `toolsx.zon`.
`--format` replaces this setting.

```zig
.{ .tools = .{ .trace = .{ .output_format = .zon } } }
```

Both formats have the same fields: `elapsed_ns`, `thread_count`, `spans`,
`paths`, `threads`, `counters` and `problems`. Times are in nanoseconds. They
hold every span and path, so `--top` and `--hide-below` change nothing.
`--sort` sets the order of `spans`. `problems` counts what was skipped or lost.

Only the data goes to standard output. Warnings and errors go to standard error.
New fields can come later. A field that is here keeps its name and type.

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

## Hot paths

A path is a span with the spans around it. The table tells which span is
expensive, and the paths tell who calls it.

```text
total%  self%      total  path
 73.8%   0.0%  448.1 ms  batch  trace.zig:57
 66.6%  66.6%  404.4 ms  ├─ sort  trace.zig:75
  7.2%   7.2%   43.6 ms  └─ fill  trace.zig:69
 26.2%  26.2%  158.7 ms  sort all batches  trace.zig:37
```

`total%` is the time of a path with the paths inside it, and `self%` is the time
without them. Both are shares of all time in spans. Equal paths of all threads are
one line. A span inside a span of the same name and location joins the outer path,
which then says `(recursive)`.

The report shows at most 30 paths, or all of them with `--top=0`. A path holds
only spans of one thread, so work that a span starts on another thread is a
separate path. A trace with no span inside another has no such part.

## Counters

A counter is a value that changes, such as the live bytes of
[`stdx.heap.StatsAllocator`](https://github.com/zmscode/stdx/blob/main/src/heap/heap.md).

```text
       start          min         peak          end   samples  counter
      137396            0       446596            0       120  live bytes
    peak at +30.0 ms, thread 11671514, in batch
```

`start` and `end` are the first and the last value by time, from all threads.
`min` and `peak` are the lowest and the highest value. The second line tells when
the peak was first reached, from the start of the first span. It also tells the
spans that were open on the thread that recorded it. Spans of other threads are
not in the list.

Samples with one name in one process are one counter. A key of `args` other than
`value` is a counter of its own, such as `io.read`. A trace that lost events can
have a wrong `start`, `min` or `peak`.

## How to act on it

- Start with the red rows. Their own code, or what they wait for, is the cost.
  The hot paths show which callers to change.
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
- A counter event with no number in `args` is skipped.
- A complete event that ends after the span around it is skipped.
- A span inside more than 4096 others is skipped.
- An event with a `ph` that is not `B`, `E`, `X`, `i`, `C` or `M` is skipped.

The command exits with 1 when the file holds no event before the damage, or is
not a trace. It exits with 2 for wrong arguments.

## Speed

A file with 2 million events and 177 MB took 0.2 s and 2.5 MB of memory on an
Apple M6, with the default `safe` build. `stdx.json` reads each line of a file
from `stdx.trace`. Other layouts go to `std.json`, which is slower. Complete
events (`X`) stay in memory until the end of the file.

## Limits

- It does not read async events, such as `b` and `e`.
- It reads at most 65536 threads and 65536 different spans. A name or a path can
  have 65536 bytes.
- It reads at most 4096 different counters, and 16 numbers of one event.
- It gives no spans for a peak in a file of complete events.
- It does not summarise instant events.
- It keeps at most 262144 paths, and warns when a trace has more.
- It compares no two traces and draws no timeline.
