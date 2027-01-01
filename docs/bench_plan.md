# Plan: `toolsx bench`

Status: draft, 2027-01-01. Nothing in this plan is built.
[bench.md](../src/bench/bench.md) tells what `bench` does today. Read
[tui_rules.md](tui_rules.md) first. The drawings below are targets, not output
from the program.

The plan has three parts: clearer output and commands, a comparison that can fail
a change, and a TUI.

## Order of work

| Step | What                                             | Where    | Size   |
| ---- | ------------------------------------------------ | -------- | ------ |
| 1    | Events in place of prints. The output stays      | 3.4      | Medium |
| 2    | Clearer output and commands                      | Part 1   | Medium |
| 3    | Better comparison of functions                   | 2.1      | Small  |
| 4    | Saved baselines                                  | 2.2      | Small  |
| 5    | A limit that fails                               | 2.3      | Small  |
| 6    | TUI: running and results views, from flags       | Part 3   | Large  |
| 7    | TUI: select view, filter, compare with           | Part 3   | Medium |
| 8    | TUI: history                                     | Part 3   | Medium |
| (?)  | Stubs for new benchmarks, only if they are needed | 2.4      | Medium |

Each step can ship alone. Step 3 comes before steps 4 and 5, because they are only
as good as the comparison. Step 6 needs the tests of section 12 of
[tui_rules.md](tui_rules.md): a fixed size, a window that is too small, resize and
keys.

## Part 1: clearer output and commands

### 1.1 Fix what misleads

| Problem seen in a real run                           | Change                                   |
| ---------------------------------------------------- | ---------------------------------------- |
| Equal code reads `1.01 times the time: slower`       | Add a smallest change that counts: 3 %   |
| `run 6/6` means benchmark 6 of 6                     | Say `benchmark 6/6`                      |
| Nearly each function result warns about outliers     | Warn only when they can change the answer |

The verdicts:

| Verdict      | When                                                           |
| ------------ | -------------------------------------------------------------- |
| slower       | the range is all above 1, and the change is 3 % or more        |
| faster       | the range is all below 1, and the change is 3 % or more        |
| same         | not slower or faster, and the range stays within 3 %           |
| unclear      | all other cases. The runs cannot tell. Say how to get more     |

These are for each comparison, with a commit or with a saved baseline. A noisy
result must not read as "same". Outliers "can change the answer" when the
mean and the median differ by 3 % or more.

### 1.2 Answer first

What ran, the totals and the answer. Then one row for each benchmark:

```text
toolsx bench  --functions --since=@-
3 benchmarks in 15.4 s
No change: all are within 3% of tnmqnlon "slow hash".

  benchmark              before       now  change
  hash.benchSum 1000     3.2 µs    3.3 µs     +1%  same
  hash.benchSum 10000   32.9 µs   33.4 µs     +1%  same
  hash.benchSum 100000   334 µs    330 µs     -1%  same

Use --details for spread, memory and warnings.
```

- With a comparison, the rows are in this order: slower, unclear, faster, same.
  Without one, they keep the same order from run to run.
- `--details` shows today's block for each benchmark, with the fixes below.
- A failed benchmark keeps its row, which says `failed`.
- Below the table, say what to doubt, such as a mean that was not stable. This
  shows without `--details`.
- In a narrow window, drop `before` first, and say so. Cut a long name, but keep
  its size, which tells the rows apart.

**Streams.** The report goes to standard output. Progress, `error:` lines and
`warning:` lines go to standard error.

**Colour.** The word carries the meaning, and colour only helps. Use the roles of
[tui_rules.md](tui_rules.md):

| Text                              | Role      |
| --------------------------------- | --------- |
| `slower`, `unclear`               | `warning` |
| `faster`                          | `success` |
| `same`                            | none      |
| `failed`, slower than the limit   | `failure` |

Today `slower` is red. It must be red only when it fails a limit.

### 1.3 Words

| Today                                    | Better                                 |
| ---------------------------------------- | -------------------------------------- |
| `1.22 times the time`                    | `22% slower`                           |
| `allocs 0.0 of 0 B in one iteration`     | `no allocations`                       |
| `50 samples of 6000`                     | only with `--details`                   |
| `time grows as size to the power -0.05`  | `time does not grow with size`          |
| `benchmarks 4.35 s` (the compile)        | `compile 4.35 s`                        |
| a sparkline with no labels               | only with `--details`, with low and high |
| `nope-cmd did not start: FileNotFound`   | see below                               |

An error says what failed, why, and how to fix it:

```text
error: cannot start nope-cmd: there is no such program. Check the name.
```

### 1.4 Command line

- `-h` and `--help` go to standard output and exit with 0. Help starts with
  examples, puts common flags first, says what each flag does and fits in 80
  columns. This can need a change in `stdx.flags`.

```text
usage: toolsx bench [commands...] [flags]

Measures commands, functions or the build.

examples:
  toolsx bench "zig version" "zig env"     compare two commands
  toolsx bench --functions                 the bench/*_bench.zig files
  toolsx bench --functions --since=main    against an earlier commit
```

- `toolsx bench` with nothing to run shows short help after the error, and exits
  with 2.
- Each failure shows once. Today it shows while it runs and again in the report.
- `--list` shows the names of the benchmarks. A `--filter` that matches nothing
  shows them too.
- `--filter` implies `--functions`.
- `--json=-` writes only JSON to standard output. The report then goes to
  standard error.

### 1.5 Terminal rules

- Print the header line at once, so that the command never looks stuck. Start the
  live line only when the work takes more than about 1 s.
- Redraw it at most 10 times a second. Say `about` before a time that is a guess.
- Cut it to the width. At 60 columns it was 72 wide.
- No live line when `TERM` is `dumb`. In a pipe, write whole lines now and then.
- Remove the live line before a report or an error.
- Each sign has an ASCII form: `us` for `µs`, `+-` for `±`, `..` for `…`, and
  the ASCII spinner and lines of `stdx`.
- Clean names, commit subjects and program output before they show.
- Builds, compiles and calls to git or jj get a time limit, as runs can.
- On Ctrl+C, say `stopping` at once, stop the programs and leave. A second Ctrl+C
  skips the cleanup. The next run must work after either.

### 1.6 What needs `stdx`

These are in [stdx_widgets.md](stdx_widgets.md) and are not built yet:

| Need                        | Widget                 |
| --------------------------- | ---------------------- |
| the table                   | 1, columns             |
| safe and cut names          | 2, safe and short text |
| the progress line           | 5, live line           |
| report header and summaries | 19, fields             |

Section 1.1, the words and the command line changes do not wait for them.

### 1.7 Tests

Section 12 of [tui_rules.md](tui_rules.md) lists them: the exact text without
colour, a pipe, `NO_COLOR`, `CLICOLOR_FORCE`, `TERM=dumb`, widths of 60, 80 and
120, a long name, a wide character, a control character, an empty result, and the
stream and exit code of each failure. Remove the lines about `bench` from its
"Known gaps" as you fix them.

## Part 2: a comparison that can fail a change

Let `bench` fail a change that makes a program slower, and make that answer one
that you can trust. `toolsx` is for checks that fail loudly and say when they are
incomplete.

There is much to build on: the report gives the ratio of two results with a 95 %
range and a verdict, `--since` and `--pick` compare with a commit, and `--json`
writes each sample, the computer and the compiler. Thus the work is small: keep a
`--json` result under a name, read it again, and add a limit.

### 2.1 Better comparison of functions

Today one process gives all samples of a function, and `--since` runs the old side
fully before the new side. A change of the computer between them (heat, other
work) then looks like a change of the code. The range also does not include the
difference between two processes, so it can be too narrow.

- Split the samples of a function into rounds, each in its own process. Start with
  5 rounds of 10 samples.
- With `.alternate_runs`, run old and new in turns, in a random order, as the
  commands do.
- Test it with two equal builds: 20 comparisons must give at most about one
  verdict of "slower" or "faster". Do this test before and after, so that
  the gain is a number.

### 2.2 Saved baselines

```bash
toolsx bench --functions --save=before
toolsx bench --functions --baseline=before
```

- `--save=<name>` writes the `--json` document to `.toolsx/bench/<name>.json`.
  Not in `.zig-cache`, which people delete. A name has letters, digits, `-` and
  `_` only.
- It writes a new file in full, then renames it, so a stopped run leaves no half
  file. It says what it wrote: `saved .toolsx/bench/before.json`.
- It does not replace a baseline without `--force`.
- This writes into the project. Add it to the exceptions of the rule in
  [style.md](style.md), with `toolsx init`.
- `--baseline=<name>` compares each benchmark with the saved one of the same name,
  and gives the same ratio, range and verdict as `--since`.
- The report lists each benchmark that is only on one side. It is not silent.
- A different computer or compiler in the file gives a clear warning, and no
  verdict.
- A damaged file, or one of a newer `version`, is an error.

A saved run and a new run are at different times, so they are not in turns. The
report says this. `--since` is the better comparison when both sides still build.

### 2.3 A limit that fails

```bash
toolsx bench --functions --since=main --max-regression=5
```

A benchmark fails when the **lower** end of the 95 % range is above the limit. With
a limit of 5, a range of 1.06 to 1.12 fails, and a range of 0.98 to 1.20 does not.
Noise alone then rarely fails a run. It needs `--since` or `--baseline`.

| Result                                          | Exit code |
| ----------------------------------------------- | --------- |
| Each benchmark is inside the limit              | 0         |
| A benchmark is slower than the limit, or failed | 1         |
| Wrong arguments                                 | 2         |
| The comparison is not complete                  | 1         |

"Not complete" means: no baseline file, a different computer, a benchmark of the
baseline that did not run, or an old commit that does not build. A gate that
cannot compare must not pass.

A range that is too wide to tell (it holds both 1 and the limit plus 1) passes,
and the report says which benchmarks these are.

The last line on standard error gives the verdict, as `check` does:

```text
bench: passed: 6 benchmarks inside the limit of 5%
bench: failed: 1 of 6 is slower than the limit of 5%
bench: failed: not complete, 2 benchmarks of the baseline did not run
```

`.max_regression_percent` in `.tools.bench` gives the default. A flag replaces
it.

### 2.4 Stubs for new benchmarks (?)

`bench` has its own harness, so it needs no benchmark library such as testingx.
What is left of the idea to make benchmarks on demand is less typing:

```bash
toolsx bench --new=src/hash/hash.zig
```

This would write one `bench*` function for each `pub fn` whose arguments it can
fill: slices of bytes, integers and an allocator. It lists the functions that it
skipped. A made benchmark has an input that means little, so the file says that
you must change it.

Build this only if writing benchmarks by hand is a real cost.

## Part 3: a TUI (early plan)

### 3.1 Aim

Let a person pick what to measure, watch it run, and look into the results
without typing a new command each time.

### 3.2 The commands stay

The TUI is a second way in, not a replacement. CI, pipes and agents need commands
that run and end, and [tui_rules.md](tui_rules.md) says that each fact in a full
screen is also in a normal command.

- Start it with `toolsx bench --tui`. A word such as `tui` would be read as a
  command to measure.
- Without a terminal, or with `TERM=dumb`, it fails and names the command to use:
  `error: --tui needs a terminal. Run toolsx bench --functions.`
- Later, `toolsx bench` with no arguments could open it on a terminal.

### 3.3 Views

**Select.** What to run, and what to compare with. The line above the keys shows
the exact command that Enter runs.

```text
 toolsx bench                                          compare with: nothing
──────────────────────────────────────────────────────────────────────────────
 [Functions]  Commands   Build   History
──────────────────────────────────────────────────────────────────────────────
 > [x] hash.benchSum        3 sizes    last 3.3 µs   2 h ago
   [x] hash.benchAlloc      3 sizes    last 17 ns    2 h ago
   [ ] parse.benchLine      1 size     never run
──────────────────────────────────────────────────────────────────────────────
 runs: toolsx bench --functions --filter=hash.
 space select  enter run  c compare  / filter  ? keys  q quit
```

**Running.** Finished rows show their result while the others wait.

```text
 toolsx bench            running 3 of 4    8.2 s, about 3 s left
──────────────────────────────────────────────────────────────────────────────
   benchmark              before       now  change
   hash.benchSum 1000     3.2 µs    3.3 µs     +1%  same
   hash.benchSum 10000   32.9 µs   33.4 µs     +1%  same
 ⠹ hash.benchSum 100000   334 µs         …          running
   hash.benchAlloc 1000                             waiting
──────────────────────────────────────────────────────────────────────────────
 ↑↓ move  enter details  l log  esc stop  ? keys  q quit
```

Esc and `q` ask before they stop a run, and "keep running" is selected. Ctrl+C
stops at once.

**Results.** The same table, with the selected benchmark beside it.

```text
 toolsx bench            2 slower, 1 same            compared with main
───────────────────────────────────────────────┬──────────────────────────────
   benchmark                now  change        │ hash.benchSum 1000
 > hash.benchSum 1000    3.6 µs    +12% slower │ mean     3.6 µs ± 92 ns
   hash.benchSum 10000    37 µs    +11% slower │ median   3.6 µs
   hash.benchAlloc 1000   17 ns     +0% same   │ range    3.5 µs to 4.1 µs
                                               │ rate     264 MiB/s
                                               │ samples  50 of 6000
                                               │ ▅█▃▁▁▁▁▁ 3.5 to 4.1 µs
───────────────────────────────────────────────┴──────────────────────────────
 ↑↓ move  enter open  r run again  s sort  ? keys  q quit
```

Below 80 columns, drop the side pane. Enter opens it as its own view.

**Compare with.** A filtered list of commits, in place of `--pick`.

**Log.** The output of the compiler and of failed benchmarks. A failed build
shows here, and the TUI stays open.

**History.** One benchmark over the past runs. Later, as it needs a line chart and
the sample count in the history file. Runs from another computer or compiler are
marked, not joined to the line. A missing run is a gap, not zero. One sentence
under the chart says what it shows, and a table gives the same values.

**States.** Design these with the views. Each says what happened and what to
press:

| State     | Text                                                          |
| --------- | ------------------------------------------------------------- |
| empty     | `There are no benchmarks. Press n to make one, or q to quit.` |
| loading   | `Compiling the benchmarks, 3 s. Press Esc to cancel.`         |
| no match  | `No benchmark matches "prase". Press Esc to clear.`           |
| error     | `The build failed. Press l for the log, or r to try again.`   |
| too small | `Need 60x15, have 48x12. Press q to quit.`                    |

**Keys** follow the table in section 10 of [tui_rules.md](tui_rules.md): `j` and
`k` move as the arrows do, Esc goes back and does not quit from the top, and
pasted text never starts an action. The selected row stays on the same benchmark
while results arrive.

### 3.4 How it is built

Today the measuring code writes to standard error itself: progress, compiler
errors and the output of failed benchmarks. A full screen cannot allow that.

**First step:** the measuring code sends events, and does not print.

```text
session ──events──> plain reporter   (today's commands)
                └─> TUI              (a queue, then Session.wake)

events: phase started, run finished, benchmark finished,
        benchmark failed, log text, all done
```

This is worth doing even without a TUI: it makes the output testable, and Part 1
then changes one file.

Keep input, state, update and draw apart. The terminal comes back on each exit:
normal, error, panic and signal.

The TUI follows the shape of `examples/live.zig` of `stdx`: the work runs in its
own task, sends events through an `Io.Queue` and calls `session.wake`. The draw
code reads no files.

`--output=inherit` cannot work in the TUI. It is refused with a clear message.

### 3.5 What `stdx` gives today

| Part of the TUI       | Use                                          |
| --------------------- | -------------------------------------------- |
| screen, resize, exit  | `Session`, `stdx.Io.Terminal.panic`           |
| panes                 | `splitRows`, `splitColumns`, `Splitter`        |
| benchmark list        | `ListState` with `draw.listRows`               |
| views                 | `Tabs`                                       |
| filter                | `TextField`                                  |
| log                   | `TextView`, `StyledText.appendAnsi`            |
| stop a run?           | `Dialog`                                     |
| mouse and focus       | `Hits`, `Focus`                               |
| activity and spread   | `draw.Spinner`, `writeSparkline`               |

A first version needs no new widget. Draw the table rows with `listRows`, because
`writeTable` gives one style to a whole row, and the verdict needs its own colour.

Wanted later, from [stdx_widgets.md](stdx_widgets.md): keys and key hints (10),
state message (11), filtered list (23), log buffer (26), diverging bar (6),
histogram (7), range plot (8) and line chart (12). Until 10 exists, write the
hint line by hand.

### 3.6 Risks

| Risk                                              | What to do                                   |
| ------------------------------------------------- | -------------------------------------------- |
| Drawing takes processor time and changes results  | Draw at most 4 times a second during a run. Compare runs with and without the TUI on equal code |
| Mouse movement wakes the program during a run     | Keep `hover` off                              |
| Ctrl+C arrives as a key, not a signal             | Cancel the run task, and check that no child program stays |
| `stop_children` and `Session` both handle signals  | Test `kill` during a run: children stop, and the terminal comes back |
| A name or a program output holds escape codes     | Clean all text before it shows               |


## Limits of today to remove

These are not new features. Do them with step 3, or earlier.

- Test `bench` on Linux.
- Test Ctrl+C during a run, and with `--timeout`.
- A copy of an old commit uses the packages of the current files for functions. At
  least warn when `build.zig.zon` differs.
- Functions have no processor time and no memory figures.

## Later

- `bench` in `toolsx check`, with a limit on its time. This is parked. The limit
  of 2.3 is what it needs first, and a future `toolsx ci` can use the same exit
  codes.
- The charts of the "graph" section of [ideas.md](ideas.md). The history file is
  their input. It keeps no sample count today, so add that before a chart shows a
  range.
- Instruction counts. Linux has them. macOS needs a test first.
- CSV and Markdown output, parameter scans for commands, delays, prepare and
  cleanup commands. Add each when a real benchmark needs it.

## Not in this plan

- Allocation statistics. `stdx.heap.StatsAllocator` gives them.
- Flame graphs, hardware counters and a sampling profiler. Use `samply`,
  Instruments or `perf`.
- A separate `bench.zon`. The settings stay in `toolsx.zon`.

## Decisions for you

| Question                                  | Proposed answer                           |
| ----------------------------------------- | ----------------------------------------- |
| Is 3 % the right smallest change?         | Yes, with a setting later                 |
| Are baselines committed to the repo?      | Your choice. The tool leaves `.gitignore` |
| Does an incomplete comparison fail?       | Yes                                       |
| Does bare `toolsx bench` open the TUI?    | Not in the first version                  |
| TUI before or after the limit that fails? | After. A gate matters more                |
| Build the stubs of 2.4?                   | Not yet                                   |
| Is Windows support needed?                | Not yet                                   |
| Is `--tui` enough as "its own command"?   | Yes                                       |
| When is the output ASCII?                 | `TERM=dumb`, or a locale without UTF-8    |
