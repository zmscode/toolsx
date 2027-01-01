# `toolsx` terminal rules

This guide says how `toolsx` should look and behave in a terminal. Read it before
you add or change any output.

It uses plain English: a relaxed form of Simplified Technical English. Sentences
are short and words are common, but it reads like a person wrote it. The code
rules are in the [style guide](style.md).

## Contents

1. [The short version](#1-the-short-version)
2. [Command line basics](#2-command-line-basics)
3. [Enough information, no more](#3-enough-information-no-more)
4. [Layout and look](#4-layout-and-look)
5. [A worked example: `trace`](#5-a-worked-example-trace)
6. [Components](#6-components)
7. [Data visualisation](#7-data-visualisation)
8. [What `stdx.Io.Terminal` gives you](#8-what-stdxioterminal-gives-you)
9. [Live output](#9-live-output)
10. [Full-screen interfaces](#10-full-screen-interfaces)
11. [Safety and access](#11-safety-and-access)
12. [Tests and review](#12-tests-and-review)
13. [Known gaps](#13-known-gaps)
14. [Sources](#14-sources)

## 1. The short version

1. **Answer first.** People run a command to learn something. Tell them.
2. **Then show why.** Give the numbers and places behind the answer.
3. **Keep the rest one step away.** A flag or a key shows more.
4. **Plain must work.** No colour, no Unicode, in a pipe: still clear.
5. **Colour has a job.** It marks meaning. It does not decorate.
6. **Say what to do next** when there is something to do.
7. **Be honest.** Say what you skipped, cut, hid or guessed.
8. **Don't break people.** Flags, exit codes and JSON are promises.

## 2. Command line basics

These come from the [Command Line Interface Guidelines](https://clig.dev/)
(clig.dev). Read that page once. This is how its ideas apply here.

### The ideas behind it

| clig.dev idea            | What it means for `toolsx`                             |
| ------------------------ | ------------------------------------------------------ |
| Humans first             | Design the default output for a person                 |
| Small parts that connect | Use stdin, stdout, stderr, exit codes and signals well |
| Be consistent            | One flag name, one meaning, in every command           |
| Say just enough          | Silence looks broken. A flood hides the answer         |
| Easy to discover         | Help has examples. Errors suggest a fix                |
| It is a conversation     | People try, fail and try again. Help the next try      |
| Feel robust              | Reply fast, show progress, never dump a stack trace    |
| Be on the user's side    | Write messages as if you want them to succeed          |

### Help

- `-h` and `--help` show help on every command. Help goes to stdout and returns 0.
- Start with examples. People read them first.
- Put the common commands and flags first. Fit in 80 columns.
- When a command needs input and has none, show short help. Don't wait on stdin.
- When you can guess a typo, suggest it. Never run the guess yourself.

```
usage: toolsx trace <file> [--top=<n>] [--sort=<column>]

Shows where the time went in a trace file.

examples:
  toolsx trace trace.json              the 20 slowest spans
  toolsx trace trace.json --top=0      every span
```

```
error: there is no command "lnt". Did you mean "lint"?
Run "toolsx --help" to see all commands.
```

### Streams and exit codes

| Stream | Put here                                                     |
| ------ | ------------------------------------------------------------ |
| stdout | what the user asked for: a report, a table, JSON, help       |
| stderr | progress, prompts, warnings, errors, and the `check` verdict |

| Exit code | Meaning            |
| --------- | ------------------ |
| 0         | the command passed |
| 1         | the command failed |
| 2         | wrong arguments    |

A skipped check is not a failure, but the summary names it.

### Errors

Say what failed, on what, why, and how to fix it. Put the fix last.

```
error: cannot read trace.json: the file does not exist
error: --pick needs a terminal. Give --since=<revision>.
src/style.zig:12:4: error: function 'detect' is 74 lines, the limit is 60 [long_functions]
```

- Use the words `error:` and `warning:`. No timestamps or log levels.
- Change Zig error names into words.
- Group errors of the same kind and give the count.
- No stack trace for bad input. An unexpected failure can show one, with where to
  report it.

### Success

Keep it short, but don't stay silent.

```
check: 2 of 2 passed
check: 1 of 1 passed, 1 skipped
made toolsx.zon
```

If you changed something, say what. Suggest a next command only when it is
clearly useful.

### Flags, input and danger

- Prefer flags to positional arguments. Every short flag has a long form.
- Use the usual names: `--help`, `--json`, `--output`, `--force`, `--dry-run`.
- Accept `-` for stdin or stdout where a file is expected.
- Flags work in any order where the parser allows it.
- Prompt only on a terminal, and always offer a flag that answers the prompt.
- Before a risky action, confirm. For a severe one, make the user type the name.
- Never take a secret from a flag or an environment variable.
- Order of settings: flag, environment, project file, user file, default.

### Robustness and the future

- Print something within 100 ms, or show that you are working.
- Give slow outside work a time limit.
- On Ctrl-C, stop quickly. A second Ctrl-C skips the cleanup.
- Expect that the last run did not clean up.
- Add, don't change. Warn before you remove a flag.
- No catch-all command and no automatic short forms. Both block new commands.
- Never send usage data without consent.

### Machine output

- Add it where a program needs the values. Send only the data to it: JSON, ZON
  or DOT.
- Add fields freely. Never rename, remove or retype one.
- Numbers stay numbers, with the unit in the name: `mean_ns`.
- Keep `bench --json=<file>`, `callgraph --format=json` and
  `trace --format=json|zon` working as they are.

## 3. Enough information, no more

This is the hardest balance. A pretty report that hides facts has failed. So has
a complete report that nobody can read.

Use three levels:

| Level    | Answers           | Example                          |
| -------- | ----------------- | -------------------------------- |
| Answer   | Did it work? Why? | `Most time is in sort`           |
| Evidence | How do you know?  | the table, with numbers          |
| Detail   | What else?        | `--top=0`, `--json`, a key press |

**Too little.** The reader cannot act.

```
check failed
```

**Too much.** The one problem is buried.

```
[info] loading toolsx.zon
[info] found 41 files
src/a.zig ... ok
src/b.zig ... ok
...300 more lines...
```

**Right.** The problem, its place, and the count.

```
== lint ==
src/b.zig:8:4: error: function 'load' is 74 lines, the limit is 60 [long_functions]
files: 41, errors: 1, warnings: 0
  long_functions: 1

check: failed: lint
```

Before you remove something, ask these:

- Can the reader still decide what to do?
- Can they still find the place in the code?
- If it is hidden, does the output say so, and how to see it?

Before you add something, ask these:

- Will someone act on it?
- Is it already on screen in another form?

When the window is narrow, hide in this order: decoration, bars, less important
columns. Never hide the answer, an error or a place.

## 4. Layout and look

### Shape of a report

```
toolsx <command>  <subject>          <- what ran
<the totals>
<the answer, in one sentence>        <- what it means

── <first part> ───────────          <- the evidence, biggest first
   ...
── <next part> ────────────
   ...

<warnings and notes>                 <- what to doubt
<verdict>                            <- last line, for long runs
```

- One blank line between groups. Indent by two spaces.
- Use alignment and space before lines and boxes.
- A titled rule separates large parts. A box is for one thing that must stand out.
- No box inside a box. No mark on every row.
- All parts of a report have the same width. A table never passes the rules.

### Colour

Use a role from [style.zig](../src/style.zig), not a raw colour.

| Role      | Use it for             | Look      |
| --------- | ---------------------- | --------- |
| `heading` | the name of a part     | bold cyan |
| `success` | passed                 | green     |
| `failure` | `error:` and failed    | bold red  |
| `warning` | look at this           | yellow    |
| `place`   | a file and line, names | bold      |
| `note`    | text you can skip      | dim       |

- Red is only for failure. A slow span is not a failure: use yellow.
- One heading colour for all parts. Four heading colours look like four meanings.
- Use the 16 basic colours, so the user's theme applies.
- No background colour in reports. No italic, blink or gradient.
- `NO_COLOR` turns colour off. `CLICOLOR_FORCE` keeps it in a pipe. Without it,
  `TERM=dumb` turns colour off too.

### Text, numbers and width

- Left-align words. Right-align numbers.
- Always give the unit. Compare values with the same precision.
- Write places as `path:line`, so editors can open them. Never cut them.
- Keep row order stable from run to run.
- Read the window size of the stream you write to. A pipe gets a fixed width.
- Measure with `draw.textWidth`, not by bytes.
- Cut names at the end and paths at the start. Show the cut.
- Test at 60, 80 and 120 columns.
- No emoji or Nerd Font icons. A symbol must be one cell wide.

## 5. A worked example: `trace`

The current `trace` report has all the facts. It can be easier to read.

| Today                                 | Better                           |
| ------------------------------------- | -------------------------------- |
| You read the table to find the answer | One sentence gives the answer    |
| A large box holds two lines           | Two plain lines                  |
| The span name is near the right side  | The name starts the row          |
| Rows are wider than the rules         | Everything fits in 80 columns    |
| Solid blocks pull the eye             | Thin bars support the numbers    |
| Four heading colours                  | One                              |
| Red means "slow"                      | Yellow marks the top cost        |
| Each `path:line` shows twice          | Places are in the call tree only |

This is a design, not output from the program. It uses the numbers of a real run.

![The proposed trace report, in colour](images/trace-report.svg)

The same text with no colour. It must still work like this:

```
toolsx trace  trace.json
158.7 ms elapsed   181 spans   4 threads, 3.8 busy on average

Most time is in sort: 404.4 ms of self time, 66.6% of all time in spans.

── spans ───────────────────────────────────────────────────────────────────────
  span             self%                 self     total count      mean      max
  sort              66.6 ━━━━━━────  404.4 ms  404.4 ms    60    6.7 ms  18.7 ms
  sort all batches  26.2 ━━────────  158.7 ms  158.7 ms     1  158.7 ms 158.7 ms
  fill               7.2 ──────────   43.6 ms   43.6 ms    60  726.4 µs   2.7 ms
  batch              0.0 ──────────  142.6 µs  448.1 ms    60    7.5 ms  21.5 ms

── call tree ───────────────────────────────────────────────────────────────────
  total%  self%       total  span
    73.8    0.0    448.1 ms  batch                   trace.zig:57
    66.6   66.6    404.4 ms  ├─ sort                 trace.zig:75
     7.2    7.2     43.6 ms  └─ fill                 trace.zig:69
    26.2   26.2    158.7 ms  sort all batches        trace.zig:37

── threads ─────────────────────────────────────────────────────────────────────
  thread           busy                              in a span
  9641600   100.0%  ━━━━━━━━━━━━━━━━━━━━━━━━          158.7 ms
  9641619    99.9%  ━━━━━━━━━━━━━━━━━━━━━━━─          158.6 ms
  9641617    95.1%  ━━━━━━━━━━━━━━━━━━━━━━──          150.9 ms
  9641618    87.4%  ━━━━━━━━━━━━━━━━━━━━────          138.7 ms

── slowest single spans ────────────────────────────────────────────────────────
  sort               18.7 ms   at +2.8 ms    thread 9641619
  sort all batches  158.7 ms   at +0 ns      thread 9641600
  fill                2.7 ms   at +133.1 µs  thread 9641618

Times are elapsed time, not CPU time.
Self time includes the time that a span waits.
```

At 60 columns, two columns and the bars get smaller, and a note says so:

```
toolsx trace  trace.json
158.7 ms elapsed   181 spans   4 threads

── spans ───────────────────────────────────────────────────
  span             self%               self count      max
  sort              66.6 ━━━━━───  404.4 ms    60  18.7 ms
  sort all batches  26.2 ━━──────  158.7 ms     1 158.7 ms
  fill               7.2 ────────   43.6 ms    60   2.7 ms
  batch              0.0 ────────  142.6 µs    60  21.5 ms
total and mean are hidden. Widen to 80 columns to see them.
```

## 6. Components

Use these building blocks. The names follow [Ratatui](https://ratatui.rs/) and
other libraries, so you can look up more designs. "Stream" means it works in a
plain report. "Screen" means it needs a full-screen `Region`.

| Component    | Use it for                | In `stdx`                   | Works in       |
| ------------ | ------------------------- | --------------------------- | -------------- |
| rule         | start of a part           | `draw.writeRule`            | stream, screen |
| block (box)  | one thing that stands out | `draw.writeBox`, `draw.Box` | stream, screen |
| gauge        | a share of a whole        | `draw.writeProgressBar`     | stream, screen |
| sparkline    | the shape of many values  | `draw.writeSparkline`       | stream, screen |
| spinner      | work of unknown length    | `draw.Spinner`              | stream, screen |
| table        | records with columns      | `draw.writeTable`           | screen         |
| list         | pick one item             | `draw.writeList`            | screen         |
| scrollbar    | where you are             | `draw.writeScrollbar`       | screen         |
| tabs         | views of the same thing   | `Tabs`                      | screen         |
| text view    | long text, logs, source   | `TextView`                  | screen         |
| text field   | filter or name input      | `TextField`                 | screen         |
| dialog, menu | confirm or choose         | `Dialog`, `Menu`            | screen         |
| tree         | nesting, such as calls    | not there yet               |                |
| bar chart    | compare a few values      | gauges, see part 7        |                |
| key hints    | what you can press        | not there yet, print a line |                |

In a plain report, make a table with aligned `print` calls, as `trace` does.

### Table

Names first, numbers right, no cell borders.

```
  name          runs      mean     change
  parse          100    1.2 ms      -3.0%
  format         100   14.8 ms     +21.4%  slower
  lint            87    0.4 ms      +0.2%
```

### Tree

Lines show nesting. Numbers stay in a column.

```
  448.1 ms  batch             trace.zig:57
  404.4 ms  ├─ sort           trace.zig:75
   43.6 ms  └─ fill           trace.zig:69
```

### Block

```
╭─ incomplete ─────────────────────────────╮
│ 2 build steps failed. Calls are missing. │
╰──────────────────────────────────────────╯
```

### Rules, status and verdict

```
── tests ─────────────────────────────────────
  passed   118
  failed     1   config_test: rejects a bad key
  never ran  2
```

## 7. Data visualisation

A chart is there to answer a question faster than numbers can. If it does not,
print the numbers.

### Do you need a chart?

| You have                          | Show                                |
| --------------------------------- | ----------------------------------- |
| one number                        | the number                          |
| one number and its history        | the number and a sparkline          |
| one share of a whole              | a gauge                             |
| two to about ten values           | ranked bars                         |
| many records with several columns | a table                             |
| exact values that people compare  | a table, with bars as a help at most |

### Pick by the question

| The question                    | Chart         | Place            |
| ------------------------------- | ------------- | ---------------- |
| Which is biggest?               | ranked bars   | report or screen |
| How much of the whole?          | gauge         | report or screen |
| Is it going up or down?         | sparkline     | report or screen |
| Better or worse than before?    | diverging bar | report or screen |
| How are the values spread?      | histogram     | report or screen |
| Do two sets of runs overlap?    | range plot    | report or screen |
| What happened, and when?        | line chart    | screen           |
| How many in each time or size?  | columns       | screen           |
| Where are the hot spots?        | heatmap       | screen           |
| What ran at the same time?      | timeline      | screen           |
| Where inside the calls is time? | icicle        | screen           |

"Screen" charts need height, focus or scrolling. A report can use one when it is
the point of the command.

The numbers in these examples are made up, except where they match the `trace`
run in part 5.

### Ranked bars

The safest terminal chart. Largest first, all bars start at the same column, and
each row has its value.

```
  self time by span                                    share of all
  sort              ━━━━━━━━━━━━━━━━━━━━━━━━━━━━ 404.4 ms    66.6%
  sort all batches  ━━━━━━━━━━                   158.7 ms    26.2%
  fill              ━━━                           43.6 ms     7.2%
  batch                                            0.1 ms     0.0%
```

Keep a natural order, such as time or size groups, when there is one.

### Gauge

For a share of a limit or a whole. The number comes with the bar.

```
  caught     ━━━━━━━━━━━━━━━━────   82%   412 of 502 mutants
  survived   ━━━─────────────────   15%    75
  timed out  ────────────────────    3%    15
```

Don't use a gauge for progress when you don't know the total. Use a spinner.

### Sparkline

Shows shape, not values. So print the value, and name what stands out.

```
  parse   1.2 ms  ▂▂▃▂▂▇▂▂   one slow run: 4.9 ms
```

Two sparklines compare only if they use the same `max`.

### Diverging bar

For change around a baseline. The sign and the word say the direction, so colour
is extra.

```
  change from baseline   faster     0     slower
  parse     -12.4%         ━━━━━━━│                faster
  format    +21.4%                │━━━━━━━━━━━━    slower
  lint       +0.2%                │                within the noise
  docs       -3.0%              ━━│                within the noise
```

Draw "within the noise" quietly. A bar must not make noise look like a result.

### Histogram

Shows what a mean hides: two groups, a long tail, outliers.

```
  parse, 97 runs                   median 12.3 ms
  11.8 ms │▇▇▇                               3
  12.0 ms │▇▇▇▇▇▇▇▇▇▇▇▇▇▇                   14
  12.2 ms │▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇  31
  12.4 ms │▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇▇      27
  12.6 ms │▇▇▇▇▇▇▇▇▇▇▇▇                     12
  12.8 ms │▇▇▇▇▇▇                            6
  13.0 ms │                                  0
  13.2 ms │                                  0
  13.4 ms │                                  0
  13.6 ms │▇▇▇▇                              4   outliers
```

Keep empty buckets. The gap is information.

### Range plot

For comparing spreads. Every row uses one scale.

```
  main              ├──▒▒┃▒▒────┤                             12.3 ms
  this change      ├─▒┃▒▒───┤                                 11.6 ms
  with cache              ├─────▒▒▒▒▒┃▒▒▒▒▒▒▒───────────┤     15.2 ms
               ┴────────┴───────┴────────┴───────┴────────┴
               10       12      14       16      18       20 ms

  ├ min   ▒ middle half   ┃ median   ┤ max
```

A range plot can start above zero, because position carries the value. A bar
cannot: its length is the value.

### Line chart

Braille characters give 2 by 4 dots in each cell.

```
  mean time of parse, last 96 commits
    16 ms ┤                                                
          ┤            ⣶                 ⢀⣀⣀⣤⣠⣤⢤⡤⣄⣀⣀    ⢀⣀⣀
  13.5 ms ┤            ⣿             ⢸⠛⠉⠉⠉⠉        ⠈⠉⠉⠉⠉⠉⠉ 
          ┤⣀⣠⢤⡤⠤⣤⢤⣀⣀⡀  ⣿ ⣀⢀⣀⣀⡤⠤⣤⢤⣤⣀⡀⣀⢸                     
    11 ms ┤        ⠉⠉⠉⠉⠉⠉⠉⠉        ⠉⠉⠉                     
          └────────────────────────────────────────────────
           95 commits ago                         now

  one spike 72 commits ago. A step up of 2.1 ms since 42 commits ago.
```

Say the finding under the chart. Braille needs a font that has it, so offer a
sparkline or a table too. Show at most two or three lines. Beyond that, draw
small charts side by side with the same scale.

### Columns

For counts in ordered groups. They need height, so use them only with room.

```
  tests by run time
  14 ┤             ██ ▁▁            
     │          ▅▅ ██ ██            
     │       ▃▃ ██ ██ ██ ██ ▁▁      
     │ ▅▅ ▇▇ ██ ██ ██ ██ ██ ██ ▅▅ ▂▂
   0 └──────────────────────────────
       1  2  3  4  5  6  7  8  9  10  ms
```

### Heatmap

For a grid of two things. Use shade characters, so it works with no colour.

```
  surviving mutants by file and kind

          cmp   math  bool  loop  ret   call
  config   ·     ·    ░░     ·     ·     ·
  lint    ░░    ▒▒    ▒▒    ██    ▓▓    ░░
  mutate   ·     ·     ·    ░░     ·    ▒▒
  trace   ▓▓     ·    ░░     ·     ·     ·

  · 0    ░ 1-2    ▒ 3-5    ▓ 6-9    █ 10 or more
```

Use one colour from weak to strong, never a rainbow. Always show the key. When
exact values matter, print the numbers in the cells.

### Timeline

For threads, jobs or build steps that run at the same time.

```
  main     ▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒
  worker 1 ░████░░████░░████░░████░░████░░████░░████░░████░░████░░█
  worker 2 ░█████░█████░█████░█████░█████░█████░█████░█████░█████··
  worker 3 ·░█████░█████░█████░█████░█████░█████░█████░█████·······
           0 ms                    79 ms                     159 ms

  █ sort   ░ fill   ▒ sort all batches   · idle
```

One cell covers several milliseconds here, so short spans can vanish or look
longer. Say how much time a cell is, and let the user zoom.

### Icicle

The flame graph, upside down. Width is time, and each row is one call deeper.

```
  [ all spans  606.8 ms                                          ]
  [ batch 73.8%                                 ][               ]
  [ sort 66.6%                             ][   ]

  too narrow to label: fill 7.2%
```

Never squeeze a label until it lies. Leave it out, and show it on focus.

### Drawing rules

- **Give a scale.** An axis, a maximum or a value on each row.
- **Start bars at zero.**
- **One scale per chart.** Never two y-axes.
- **Keep the scale still** in a live view. A scale that moves hides change.
- **Don't let a value vanish.** A thin bar rounds small values to nothing. Print
  the number, or `<0.1%`, so it is not read as zero.
- **Say what you merged.** "others (14)" is honest. Silently dropping rows is not.
- **Missing is not zero.** Show a gap or `-`.
- **Sum up in words.** One line that states what the chart shows.

### Colour in charts

| Job                       | Colour                          |
| ------------------------- | ------------------------------- |
| one series                | one colour for all bars         |
| one item is the point     | colour it, dim the rest         |
| weak to strong            | one colour, dim to bright       |
| better or worse           | green and red, with sign and word |
| several series            | a few colours, each with a name |

A colour follows the thing, not its rank. `sort` keeps its colour when the order
changes.

### Without Unicode or colour

| Unicode          | ASCII                                   |
| ---------------- | --------------------------------------- |
| `━━──`           | `##--`                                  |
| `▁▂▃▅▇`          | `_.-+#`                                 |
| `░▒▓█`           | `.:*#`                                  |
| `├─` `└─`        | `\|-` `\`-`                              |
| braille line     | a sparkline in ASCII, or only the table |

A screen reader cannot read any chart. The words and numbers must be enough.

### In a full screen

- Use the arrow keys to move a cursor over bars or points. Show the exact value
  in one fixed line.
- Sort and filter with keys, and show which sort is on.
- Redraw at a steady rate, and let the user pause.
- Mark old data as old.
- When the pane gets small, go from chart to sparkline to number.

### What `stdx` draws

| Chart                    | How                                          |
| ------------------------ | -------------------------------------------- |
| gauge, ranked bars       | `draw.writeProgressBar`                      |
| sparkline                | `draw.writeSparkline`, values are `u64`       |
| diverging bar, histogram | write the characters yourself                |
| heatmap, timeline        | write the cells yourself, with a `Style`      |
| columns, line, icicle    | not there. Add them to `stdx` when needed     |

Two details to know:

- `writeSparkline` scales from zero. Values that are close together look flat.
  Subtract the smallest value first, and say that you did.
- The `.line` fill moves in whole cells and rounds down. `.blocks` moves in
  eighths.

Ranked bars for a plain report:

```zig
const std = @import("std");
const stdx = @import("stdx");

const draw = stdx.Io.Terminal.draw;

const Span = struct { name: []const u8, self_ns: u64 };

/// Ranked bars. `spans` is sorted, largest first.
fn bars(terminal: std.Io.Terminal, spans: []const Span) !void {
    if (spans.len == 0) return;
    const largest: f64 = @floatFromInt(@max(spans[0].self_ns, 1));

    for (spans) |span| {
        const ns: f64 = @floatFromInt(span.self_ns);
        try terminal.writer.print("  {s:<18}", .{span.name});
        try draw.writeProgressBar(terminal, ns / largest, .{
            .width = 28,
            .fill = .line,
            .empty_style = .{ .dim = true },
        });
        try terminal.writer.print("{d:>8.1} ms\n", .{ns / std.time.ns_per_ms});
    }
}
```

## 8. What `stdx.Io.Terminal` gives you

Check `stdx` before you write terminal code. It does far more than colour. Its
own guide is `src/Io/Terminal/terminal.md` in the
[stdx](https://github.com/zmscode/stdx) repository.

| Area    | What you get                                                        |
| ------- | ------------------------------------------------------------------- |
| Style   | 16, 256 and 24-bit colour, bold, dim, underline shapes, themes      |
| Links   | `writeHyperlink`, `writeFileUri`: click a place to open it          |
| Drawing | rules, boxes, bars, sparklines, spinners, ASCII forms of each       |
| Screen  | `Session`, `Screen`, `Region` splits, redraws only changed cells    |
| Widgets | list state, table, text field, text view, tabs, dialog, menu, focus |
| Input   | keys, mouse, paste, resize, focus, extended keys                    |
| System  | window size, clipboard, title, notifications, capability detection  |
| Safety  | `panic` and `TerminalGuard` put the terminal back                   |

Limits to remember:

- It gives you parts, not a framework. You own the loop and the state.
- A table has at most 32 columns. Each row is one line.
- A box cuts long rows. It does not wrap them.
- `textWidth` is good, but a rare character can be measured wrong.
- `writeStyled` and `writeHyperlink` do not clean your text.
- ASCII forms exist, but you must choose them. Nothing switches by itself.
- Windows and Linux builds compile, but its tests did not run there.

Links are a good upgrade for `toolsx`: a `path:line` can be clickable and still
read as plain text.

If a part is missing, add it to `stdx`. Don't write escape codes in `toolsx`.
The missing parts are listed in [stdx_widgets.md](stdx_widgets.md).

### A report

```zig
const std = @import("std");
const stdx = @import("stdx");

const draw = stdx.Io.Terminal.draw;
const writeStyled = stdx.Io.Terminal.writeStyled;

fn report(terminal: std.Io.Terminal, width: u16) !void {
    const dim: stdx.Io.Terminal.Style = .{ .dim = true };

    try draw.writeRule(terminal, width, .{ .title = "spans" });
    try terminal.writer.writeAll("  sort  66.6 ");
    try draw.writeProgressBar(terminal, 0.666, .{
        .width = 10,
        .fill = .line, // Use .ascii when Unicode is not safe.
        .empty_style = dim,
    });
    try terminal.writer.writeAll("  404.4 ms\n  trend ");
    try draw.writeSparkline(terminal, &.{ 1, 3, 7, 4, 2 }, .{});
    try terminal.writer.writeByte('\n');
    try writeStyled(terminal, dim, "12 more rows. Show all with --top=0\n");
}
```

### A full screen

```zig
const std = @import("std");
const stdx = @import("stdx");

const Terminal = stdx.Io.Terminal;

fn browse(
    io: std.Io,
    gpa: std.mem.Allocator,
    environ: *const std.process.Environ.Map,
) !void {
    const session: *Terminal.Session = try .start(io, gpa, .{ .environ = environ });
    defer session.stop();

    const rows: []const []const []const u8 = &.{
        &.{ "sort", "404.4 ms" },
        &.{ "fill", "43.6 ms" },
    };
    var state: Terminal.ListState = .{};
    var is_open = true;
    while (is_open) {
        const area = try session.frame();
        const body, const hints = area.splitRows(.{ .fill, .{ .fixed = 1 } });
        Terminal.draw.writeTable(body, rows, &state, .{
            .widths = &.{ .fill, .{ .fixed = 10 } },
            .header = &.{ "span", "self" },
        });
        hints.print("q quit", .{ .dim = true });
        try session.render();

        const event = try session.next(null) orelse continue;
        is_open = !(event == .key and event.key.is(.char('q')));
    }
}
```

A real program also sets `pub const panic = stdx.Io.Terminal.panic;` in its root
file.

## 9. Live output

- Show it only for work that takes more than about a second.
- It goes to stderr, never into the result.
- Redraw one line only on a terminal, when `TERM` is not `dumb` and no other
  program writes there.
- Redraw at most 10 times a second. Never let the line pass the window width.
- Say what runs, how far it is and how long it took.
- Estimate time left only from measured runs, and say `about`.
- Remove the line before you print a report or an error.

On a terminal, one line that changes:

```
⠹ measure  parse  run 37/100  4.20 s elapsed, about 7.10 s left
```

In a pipe or CI, whole lines, now and then:

```
warmup   parse  12.4 ms elapsed
measure  parse  run 1/100  120.0 ms elapsed
```

## 10. Full-screen interfaces

There is none yet. The graph tool in [ideas.md](ideas.md) would be the first.

Build one only when people need to explore: move, filter, zoom or compare. A
report you read once should stay a report.

- Start it with its own command. Every fact in it is also in a normal command.
- Without a terminal, or with `TERM=dumb`, fail and name that command.
- Keep input, state, update and draw apart. Draw reads no files.
- Slow work runs in a task, and the user can cancel it.
- Restore the terminal on every exit: normal, error, panic and signal.

### Main view

One main area, details beside it when there is room, keys at the bottom.

```
 toolsx trace  trace.json        158.7 ms   181 spans   4 threads
──────────────────────────────────────────────────────────────────
   span              self%       self  │ sort
 > sort               66.6   404.4 ms  │ trace.zig:75
   sort all batches   26.2   158.7 ms  │
   fill                7.2    43.6 ms  │ count       60
   batch               0.0   142.6 µs  │ mean    6.7 ms
                                       │ max    18.7 ms
                                       │ ▂▃▂▇▃▂▂▃
──────────────────────────────────────────────────────────────────
 ↑↓ move   enter open   / filter   s sort   ? keys   q quit
```

Below 80 columns, drop the side pane. Enter opens it as its own view.

### States

Design these first, not last. Each says what happened and what to press.

```
No spans match "prase".                      (empty)
Press Esc to clear the filter.

⠼ Reading trace.json  12 MiB of 40 MiB       (loading)
Press Esc to cancel.

Cannot read trace.json: it is not a trace.   (error)
Press r to try again, or q to quit.

Window too small. Need 60x15, have 48x12.    (too small)
Press q to quit.
```

### Confirm

Show the exact command. The safe choice is selected.

```
╭─ Run this command? ────────────────╮
│ zig build test --summary all       │
│                                    │
│              [ Cancel ]     Run    │
╰────────────────────────────────────╯
```

### Keys

| Key             | Action                                       |
| --------------- | -------------------------------------------- |
| arrows, `j` `k` | move (not while typing)                      |
| Enter           | open or confirm                              |
| Esc             | back one step. It does not quit from the top |
| `q`             | quit (not while typing)                      |
| Ctrl-C          | quit or cancel, always                       |
| `/`             | filter                                       |
| `?`             | show all keys                                |
| Tab, Shift-Tab  | next or previous pane                        |

- Everything works from the keyboard. The mouse is extra.
- Pasted text is only text. It never triggers an action.
- Selection must show without colour: add a `>` marker (`ListOptions.marker`).
- Keep the selection on the same item when data changes.
- Don't animate, except a spinner.

## 11. Safety and access

**Text from outside** can hold escape codes: file names, span names, commit
subjects, test names, program output.

- Replace control characters before you print, as `writeClean` does in
  [trace/report.zig](../src/trace/report.zig).
- `writeWithoutEscapes` removes escape codes, but keeps other control characters.
- Keep the stored and JSON values as they were.

**Screen readers and agents** read text in order.

- A line that repaints is noise. The pipe form of progress is the readable form.
- Never carry meaning only in colour, position or a drawing.
- Don't print the same fact twice. Show failures in full and passes briefly.

## 12. Tests and review

Test these:

- the exact text with colour off;
- a pipe: no escape bytes and no live line;
- `NO_COLOR`, `CLICOLOR_FORCE` and `TERM=dumb`;
- widths of 60, 80 and 120;
- a long name, a wide character, a control character and an empty result;
- the stream and exit code of each failure;
- for a full screen: keys, a fixed-size frame, too small, and resize.

Before you finish, check:

- [ ] The answer is easy to find.
- [ ] Every number has a unit, and every problem has a place.
- [ ] It is clear with no colour.
- [ ] Nothing is hidden without a note.
- [ ] It fits the window.
- [ ] Each error says what to do.
- [ ] Every element earns its space.

## 13. Known gaps

The code did not follow these rules on 2027-01-01. Remove a line when you fix it.

- The live line of `bench` is not cut to the window
  ([progress.zig](../src/bench/progress.zig)). A long line wraps, and the next
  draw clears only its last row.
- The live line also starts when `TERM` is `dumb`.
- `trace` and `bench` have no ASCII form for boxes, bars and sparklines.
- `trace` draws at least 72 columns, and its table can be wider than its rules
  ([report.zig](../src/trace/report.zig)).
- `trace` uses red for "slow" and four heading colours.
- An unknown command prints the usage text. It does not name the word or suggest
  one.
- There is no `--version`.
- `bench --pick` prints commit subjects without cleaning them
  (`src/bench/revisions.zig`).
- `writeClean` misses the control characters from U+0080 to U+009F.
- `TERM=dumb` does not turn colour off. The detection in `std` does not check it.
- A `trace` span name of more than 40 cells runs into the file path.
- `trace` errors show Zig names, such as `FileNotFound`.
- `trace` does not say when a file has no spans.
- `trace` does not take `-` for stdin.
- A command with a missing argument shows an error, not short help.

## 14. Sources

Command line rules:

- [Command Line Interface Guidelines](https://clig.dev/)
- [yogin16/better-cli](https://github.com/yogin16/better-cli/)

Design guides:

- [tui-visual-design](https://github.com/JosiahSiegel/claude-plugin-marketplace/blob/5a1b1123b9e50aa9a66a61005ca6fe012cc7442d/plugins/tui-master/skills/tui-visual-design/SKILL.md)
- [gfargo/tui-design-skill](https://github.com/gfargo/tui-design-skill)
- [pageton/tui-design-skill](https://github.com/pageton/tui-design-skill)

Component libraries to look at for ideas:

- [Ratatui](https://ratatui.rs/), its
  [kit examples](https://yexiyue.github.io/ratatui-kit/examples/) and
  [awesome-ratatui](https://github.com/ratatui/awesome-ratatui)
- [OpenTUI components](https://opentui.com/docs/components/) and its
  [Zig module](https://opentui.com/docs/native/zig/)
- [terminal-kit](https://github.com/cronvel/terminal-kit)
- [blessed](https://github.com/chjj/blessed)
- [Bubble Tea](https://github.com/charmbracelet/bubbletea) and
  [Lip Gloss](https://github.com/charmbracelet/lipgloss)
- [Textual](https://github.com/textualize/textual/)

### Where we differ

| Advice                      | Our choice                      | Why                                        |
| --------------------------- | ------------------------------- | ------------------------------------------ |
| page long output (clig.dev) | no pager                        | reports are short, and some can limit rows |
| `--no-color`, `FORCE_COLOR` | `NO_COLOR` and `CLICOLOR_FORCE` | the same as `zig`                          |
| `--json` everywhere         | only where a program needs it   | each format is a promise to keep           |
| many exit codes             | 0, 1 and 2                      | no caller needs more                       |
| emoji and rich effects      | words, thin bars, 16 colours    | a check tool should be calm                |
