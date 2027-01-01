# New tools: tracing, allocation statistics, benchmarks

_Written 2027-01-01, with Zig 0.17.1. Nothing here is built. The numbers are from
small experiments on an Apple M6 with macOS and `ReleaseSafe`._

This replaces a longer list of profiling ideas. Most of that list rebuilt tools
that exist. What is left is four pieces of work.

## Summary

| Order | What                  | Where                | Why                                                    | Size   |
| ----- | --------------------- | -------------------- | ------------------------------------------------------ | ------ |
| 1     | Tracing               | `stdx.trace`         | `std` has no event recorder                            | Medium |
| 2     | Dump on a crash       | part of `stdx.trace` | The last events before a panic show how it happened    | Small  |
| 3     | Save and compare runs | `toolsx bench`       | `bench` compares commands, but not with an earlier run | Small  |
| 4     | Allocation statistics | `stdx.heap`          | `std` finds leaks, but does not say who allocates most | Medium |

Code that is linked into the measured program goes in `stdx`, because `stdx` must
not depend on `toolsx`. Tracing needs no new `toolsx` command.

## 1. Tracing

### Goal

A program marks parts of its code. It records when each part starts and ends, on
each thread, and writes a file that [Perfetto](https://ui.perfetto.dev/) opens.

### What you write

A sketch, not a final API:

```zig
const trace = @import("stdx").trace;

fn loadIndex(path: []const u8) !Index {
    const span = trace.begin(@src(), "load index");
    defer span.end();

    trace.counter("files", file_count);
    trace.instant("cache miss");
}

pub fn main(init: std.process.Init) !void {
    trace.start(init.io, .{ .events_per_thread = 64 * 1024 });
    defer trace.writeFile(init.io, "trace.json") catch {};
}
```

### One event

```zig
const Site = struct { name: []const u8, source: std.builtin.SourceLocation };

const Event = extern struct {
    time_ns: u64,
    site: *const Site, // static data, so no string is copied
    value: u64,        // for a counter
    kind: Kind,        // begin, end, instant, counter
};
```

- An event is 32 bytes. 64 Ki events are 2 MiB for each thread.
- `begin` takes its name at compile time, so each call site has one static
  `Site`. The event holds a pointer, and no table of strings is needed.
- `file_count` and other values go in `value`. There are no free-form arguments
  in the first version.

### Buffers and threads

- Each thread writes to its own ring. The hot path has no lock and no atomic
  read-modify-write.
- Do **not** put the ring itself in a `threadlocal`. That memory goes away when
  the thread ends, and its events go with it. Keep a fixed array of rings in
  static memory, and let a `threadlocal` pointer name one of them. A thread takes
  a ring with one atomic add, at its first event.
- When all rings are taken, count the dropped events and write the count to the
  file.
- A full ring overwrites its oldest events. This is what a crash dump needs, and
  it removes the need for a second "circular buffer" mode.
- Get the thread id from `std.Thread.getCurrentId()` once, when the thread takes
  its ring.
- The first version records threads, not async tasks. A span that starts on one
  thread and ends on a different one gives a wrong picture.

### Time

| Source                          | Cost for each event | Smallest step |
| ------------------------------- | ------------------- | ------------- |
| `std.Io.Clock.awake.now(io)`    | about 15 ns         | 41 ns         |
| `cntvct_el0`, with inline `asm` | about 0.7 ns        | 41 ns         |

Use `Io.Clock.awake`. It is portable, and a span then costs about 30 ns. The
counter is a later option if the cost shows in a real program. It needs code for
each CPU and a conversion to nanoseconds.

A span shorter than about 40 ns has no useful length. Do not trace such code: use
`stdx.bench` on it.

### Off by default

A build option turns tracing on. When it is off, `Span` has no fields, and
`begin` and `end` have empty bodies, so the calls compile to nothing. Check this
with a test of `@sizeOf(Span) == 0`, and look at the assembly once.

Make it a build option of `stdx`, as `log_export` is. One setting then covers the
program and each library that adds spans.

### Output

Write the Chrome Trace Event Format, which is JSON. Perfetto reads it.

```json
{
	"traceEvents": [
		{ "ph": "B", "name": "load index", "ts": 12.041, "pid": 1, "tid": 9308517 },
		{ "ph": "E", "ts": 98.5, "pid": 1, "tid": 9308517 },
		{ "ph": "C", "name": "files", "ts": 99.0, "pid": 1, "tid": 9308517, "args": { "value": 42 } },
		{ "ph": "i", "name": "cache miss", "ts": 99.2, "pid": 1, "tid": 9308517, "s": "t" }
	]
}
```

- `ts` is in microseconds and can have a fraction.
- A ring that wrapped can hold an end with no start: leave it out. A span that did
  not end needs an end at the time of the last event.
- Names can hold quotes. Use `std.json` to write strings.
- A custom binary format is not needed. Add one only if the JSON is too large or
  too slow to write.

### Tests

- The order and the nesting of events, with a clock that the test controls.
- A wrapped ring: no end without a start in the output.
- Two threads, and more threads than rings.
- The output parses as JSON.
- With tracing off, `Span` has size 0.

### Left out of the first version

Sampling, automatic spans for allocators, files and mutexes, and configuration
files. A program can put a span around a lock or a read by hand. Add a wrapper
when you have written the same span many times.

## 2. Dump on a crash

### Goal

When the program panics or has a segmentation fault, write the rings to a file.
This is the whole of the old `record` tool.

### The hooks

A library cannot install these. The root file of the program must declare them:

```zig
pub const panic = std.debug.FullPanic(stdx.trace.onPanic);

pub const debug = struct {
    pub const handleSegfault = stdx.trace.onSegfault;
};
```

`onPanic` writes the file and then calls `std.debug.defaultPanic`. `onSegfault`
does the same with `std.debug.defaultHandleSegfault`. An experiment showed that
both hooks run, and that the normal stack trace still prints after them.

### Limits

- The segfault hook runs only when the handler of `std` is on. By default, that
  is in builds with safety checks. For `ReleaseFast`, set
  `std_options.enable_segfault_handler`.
- A kill signal, or `@trap`, runs no hook.
- Other threads can still write while one thread dumps. Set an atomic "stop" flag
  first. An event that is half new can have a wrong time, so the reader must
  accept events out of order.
- A panic during the dump must not start a second dump. Use a flag.
- The handler must not allocate. Format into a fixed buffer.

### Not yet tested

The experiment only printed a line from each hook. It did not write a file from a
signal handler. Build that part first, and test it with a child process that
crashes.

A failed `std.debug.assert` is a panic in safe builds, so it needs no hook of its
own. A failed test expectation returns an error and does not dump.

## 3. Save and compare benchmark runs

### What exists

`toolsx bench` already has warmup runs, a number of runs, a timeout, benchmarks in
`toolsx.zon`, alternate runs, the mean, deviation, median, range, peak memory, a
histogram, warnings for outliers, and a comparison of the commands in one call.
See [bench.md](../src/bench/bench.md). The settings stay in `toolsx.zon`: a
separate `bench.zon` is not needed.

### What to add

```bash
toolsx bench --save=before
toolsx bench --baseline=before
```

- `--save=<name>` writes each sample to `.toolsx/bench/<name>.zon`, with the
  command, the Zig version and the system. Do not use `.zig-cache/`, which people
  delete.
- `--baseline=<name>` shows the change of the median for each benchmark with the
  same name.
- `--max-regression=<percent>` exits with 1 when a median is slower by more.
  This is what makes it useful in `check` or CI.

### The hard part

A small difference can be noise. `bench.md` already says that the ratio has no
uncertainty. Before a run counts as a regression, require both:

1. the median changed by more than the limit, and
2. the middle halves of the two sets of samples do not overlap.

`stdx.math.SampleSummary` already gives the quartiles. A better statistical test
can come later.

A baseline from a different computer means nothing. Refuse it, or warn clearly.
For CI, measure the old commit and the new one in the same job.

### Not added

CSV export, delays between runs, and prepare and cleanup commands. Add each when a
real benchmark needs it. `sh -c` covers most of the last two.

## 4. Allocation statistics

### What exists

| Need                                      | Use                           |
| ----------------------------------------- | ----------------------------- |
| Leaks and double frees, with stack traces | `std.heap.SafeAllocator`      |
| Use of freed memory, past the end         | `stdx.testing.GuardAllocator` |
| Live bytes, peak, number of allocations   | `stdx.heap.CountingAllocator` |

So leak detection is done. Do not build it again.

### What is missing

Which lines of code allocate the most, the most often, and for the longest time.

### Design

An allocator that wraps another one, as `CountingAllocator` does. Each function of
`std.mem.Allocator.VTable` gets the return address, which names the call site
almost for free.

- One address is often not enough: it can point into `ArrayList`, not into your
  code. A capture of 8 frames with `std.debug.captureCurrentStackTrace` took about
  450 to 500 ns. Make the depth an option, and use more than 1 only when asked.
- Keep a table of call sites: count, bytes, live bytes and peak. Keep a second
  table from each pointer to its site and start time, for lifetimes.
- The tables need memory from a separate allocator, and a lock. This allocator is
  for investigation, not for release builds.
- Print a report at the end, sorted by bytes. Turn addresses into file and line
  only then.
- Later, emit the live bytes as a trace counter. Perfetto then shows memory over
  time, with no code of ours.

Before you build it, try Instruments (Allocations) on a program of yours. Build
this only if that is not good enough.

## Rejected

| Idea                                       | Reason                                                                     | Use instead                   |
| ------------------------------------------ | -------------------------------------------------------------------------- | ----------------------------- |
| `toolsx profile`, a sampling profiler      | Much code for each platform                                                | `samply`, Instruments, `perf` |
| Flame and icicle graphs                    | The profilers above draw them                                              | `samply`                      |
| Hardware counters                          | Platform interfaces, limited on macOS                                      | Instruments, `perf`           |
| `timeline`, `inspect`, a GUI, dashboards   | Perfetto views, filters and queries traces                                 | Perfetto                      |
| `monitor`                                  | Not specific to Zig                                                        | Activity Monitor, `htop`      |
| `contention`                               | Spans around locks give the basics                                         | Instruments, Tracy            |
| `async`                                    | The async parts of Zig still change                                        | Look again later              |
| Spans added without a change to a function | Comptime can make a wrapper, but not change a body or redirect its callers | `trace.begin` by hand         |
| A shared runtime and a unified profiler    | Only tracing exists to share it. Split it out when a second user appears   |                               |

`samply` and `xctrace` are installed on this computer. None of the tools in the
last column was tried on your programs for this report.

## Open questions

1. Which program do you want to trace first? Its needs should set the API.
2. Should `stdx` log records also appear in the trace as instant events?
3. Should traces and allocation reports work on Windows? `bench` does not.
4. Where should saved baselines be: in the repository, or only on the computer?
