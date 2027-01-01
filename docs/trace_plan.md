# Plan for `toolsx trace`

Last updated on 2027-01-01. This is a plan.

| Part | State |
| --- | --- |
| JSON and ZON output | built |
| Counters in the report and the data | built |
| The other report fixes | not built |
| The interactive view | not built, and [not yet the default](#decided) |

The plan has two parts:

1. **Fix the report**: the output that `toolsx trace` prints today.
2. **Add an interactive view**: a full-screen interface to explore a trace.

The look and behaviour follow the [terminal rules](tui_rules.md).

## Contents

- [Goal](#goal)
- [Part 1: fix the report](#part-1-fix-the-report)
- [Part 2: the interactive view](#part-2-the-interactive-view)
- [What `stdx` gives us](#what-stdx-gives-us)
- [How to build it](#how-to-build-it)
- [Idea: saved state](#idea-saved-state)
- [Decided](#decided)
- [Decisions to make](#decisions-to-make)

## Goal

Show where the time goes, so that you can act on it. Each view must help to
answer one of these:

- Which span costs the most?
- Who calls it?
- Is it always slow, or only sometimes?
- Where is the code?
- What did a counter, such as the live memory, reach, and in which span?

## Part 1: fix the report

The interactive view does not replace the report. Pipes, CI and agents need the
report, so fix it first.

### Faults

| Fault | What happens now | What should happen |
| --- | --- | --- |
| Long span name | A name of more than 40 cells runs into the file path. The row gets about 200 cells wide. | Cut the name and show the cut. Keep a space before the path. |
| Error text | `cannot read nope.json: FileNotFound` | `cannot read nope.json: the file does not exist` |
| Empty trace | A box that shows `0 ns elapsed`, and exit code 0 | `trace.json has no spans.` |

### Layout

[This drawing](images/trace-report.svg) shows the target. It is a design, not
output from the program.

- Give the answer first, in one sentence.
- Put the span name at the start of each row.
- Fit in 80 columns.
- Show `path:line` only in the call tree.
- Replace the box with two plain lines, and use thinner bars.
- Use one heading colour, and yellow for the top cost. Keep red for failures.
- Mark a rare slow call with a word, not with colour alone.

The report also has a **counters** part: the start, lowest, peak and end of each
counter, and where the peak was. Give it the same layout.

[`stdx.heap.StatsAllocator`](https://github.com/zmscode/stdx/blob/main/src/heap/heap.md)
can write its live bytes as a counter, with the `.trace_counter` option. This is
in the local copy of `stdx`.

### Plain output

The report must work with no colour and no Unicode. Give the rules, bars and
tree lines an ASCII form. Turn colour off when `TERM` is `dumb`, also in a
terminal. `CLICOLOR_FORCE` still keeps colour in a pipe.

### Command line

| Change | Detail |
| --- | --- |
| Better `--help` | Start with examples, and give one line for each flag. Say that `--hide-below` is a percentage. |
| No file given | Show short help with one example, and keep exit code 2. |
| `-` for stdin | `/dev/stdin` works today, `-` does not. |
| JSON and ZON | **Done.** `--format=json` or `zon`, or `.output_format` in `toolsx.zon`. |
| `--span=<name>` | One span: its spread of times, its slowest calls and its callers. |
| Links | Make `path:line` open the file, with `writeFileUri`, when the file exists. |

## Part 2: the interactive view

### How it starts

```bash
toolsx trace trace.json
```

| Where it runs | What you get |
| --- | --- |
| A terminal | the interactive view, once it is the [default](#decided) |
| A pipe, a file or CI | the report |
| `TERM=dumb` | the report |
| With `--report` | the report |
| With `--format=json` or `zon`, also from `toolsx.zon` | the data |

The flags `--sort`, `--top` and `--hide-below` set how the view starts.

The view needs a terminal for both input and output. With `--interactive` and
no terminal, or with `TERM=dumb`, fail and name the report command. Exit codes
stay the same: 0 passed, 1 failed, 2 wrong arguments.

This differs from one of the [terminal rules](tui_rules.md#10-full-screen-interfaces),
which says to give a full screen its own command. See [Decided](#decided).

### The screen

The screen has four areas, from top to bottom:

1. **Header**: the file name, the elapsed time, and the number of spans and threads.
2. **Tabs**: Spans, Call tree, Threads and Counters.
3. **Main area**: a list on the left, and details of the selected row on the right.
4. **Key line**: the keys that work now.

Below 80 columns, the details move to their own screen, and Enter opens it.
Below 60 by 15, the view shows only the size that it needs and how to quit.

### The tabs

| Tab | One row for each | It shows | Enter does |
| --- | --- | --- | --- |
| Spans | span | name, share of self time, bar, self time, count | opens the details |
| Call tree | chain of spans | tree lines, name, total time, self time | opens or closes the branch |
| Threads | thread | thread number, share of time in a span, bar | nothing at first |
| Counters | counter | name, start, lowest, peak, end | shows the time and spans of the peak |

Hide the Counters tab when a trace has no counter.

### Details of one span

| Item | Why it helps | Ready now? |
| --- | --- | --- |
| Total, self, count, mean, longest | the basic facts | yes |
| Callers and children | shows why the span runs so often | yes, from the call tree |
| Spread of call times | tells "always slow" from "sometimes slow" | no, see [data](#data) |
| Slowest calls, with time and thread | finds them in a viewer | only the slowest one |
| Source at `path:line` | read the code without leaving | no, and only when the file is found |

### Keys

| Key | Action |
| --- | --- |
| up, down, `j`, `k` | move |
| Tab, Shift-Tab | next or previous tab |
| Enter | open |
| Esc | back one step. It does not quit from the top |
| `/` | filter by name |
| `s` | change the sort column |
| `e` | open the code in your editor |
| `c` | copy `path:line` |
| `?` | show all keys |
| `q`, Ctrl-C | quit |

While you type in the filter, `j`, `k` and `q` are text. Pasted text is only
text. It never starts an action.

The selected row stays on the same item when you sort or filter. Nothing moves
on its own.

The mouse can select a row, change the tab and scroll. Each action also works
from the keyboard.

### Every fact has a command

The [terminal rules](tui_rules.md#10-full-screen-interfaces) ask that each fact
in the view is also in a normal command. The spread of call times and the
slowest calls are new facts. Add them to `--span=<name>` and to the JSON and ZON
output in the same step that adds them to the view.

### Without colour

With `NO_COLOR`, a colour cannot show the selected row. Put `>` before it. The
active tab and the warnings need a mark or a word in the same way. Where
Unicode is not safe, use the ASCII forms of the lines and bars.

### Messages

| State | Text |
| --- | --- |
| No match | `No spans match "prase". Press Esc to clear the filter.` |
| Empty trace | `This trace has no spans. Press q to quit.` |
| Damaged or cut file | a line under the header that says what was left out |
| Small window | `Window too small. Need 60x15, have 48x12. Press q to quit.` |
| Reading a large file | `Reading trace.json` on stderr, before the view opens |

A file that cannot be read does not open the view. The error prints as usual.

## What `stdx` gives us

This comes from `src/Io/Terminal` and its `terminal.md` in
[stdx](https://github.com/zmscode/stdx).

### Ready to use

| Need | Use |
| --- | --- |
| Start, stop, restore the terminal | `Terminal.Session` |
| Draw only what changed | `Screen`, `Region` |
| Split the screen | `splitRows`, `splitColumns`, `widgets.Splitter` |
| Keys, mouse, resize | `Session.next` |
| Lists with a custom row | `draw.listRows`, `ListState` |
| Tabs | `Tabs` |
| Filter input | `TextField` |
| Source view with line numbers | `TextView` |
| Bars, spread chart | `draw.writeProgressBar`, `draw.writeSparkline` |
| Open an editor and come back | `Session.runProgram` |
| Copy text | `Session.copyToClipboard` |
| Mouse targets, focus | `Hits`, `Focus` |
| Colours for dark and light | `Theme` |
| Test without a terminal | `Screen.writeText` |

Use `listRows` and not `writeTable` for the spans. A table row has one style,
and our rows need a bar and a marked value.

`examples/browse.zig` in `stdx` is the closest model. It has a list, a preview,
tabs, a filter, a split and mouse support.

### New in the local copy

Most parts that [stdx_widgets.md](stdx_widgets.md) asks for are now in the local
copy of `stdx`. `toolsx` does not use them yet, because its pin is older. Read
each API before you use it.

| Part | Use | Helps with |
| --- | --- | --- |
| Tree lines | `draw.Tree` | the call tree, in the report and the view |
| Columns | `draw.Columns`, `draw.fitWidths` | report rows that fit the window |
| Bars | `draw.writeBars` | ranked spans |
| Short and safe text | `draw.truncate`, `Terminal.writeSafe` | the long name fault |
| Keys and hints | `Terminal.Binding`, `findAction`, `draw.writeHints`, `draw.writeKeyHelp` | the key line and `?` |
| Filter | `Terminal.Filter` | `/` |
| Histogram | `draw.bin`, `draw.writeHistogram` | spread of call times |

No state message, line chart, heatmap, timeline or icicle was found in
`widgets/`. Centre the messages by hand, and leave the other views for later.

### The version that we use

`build.zig.zon` pins `stdx` at `f37c4b15`. The local copy is newer. `toolsx` built
against it on 2027-01-01 with `zig build --fork=../stdx`. Move the pin before you
start part 1.

## How to build it

### Data

The reader keeps totals, chains of spans, threads and counters. It does not keep
each call or each counter sample. That is enough for the four tabs and for
callers. A chart of a counter over time needs a fixed number of time groups for
each counter.

For the spread and the slowest calls, add two things to each span while the file
is read:

- counts of calls in 32 groups by length, each group twice as long as the one before;
- the 8 longest calls, with their start time and thread.

Both have a fixed size, so memory does not grow with the number of calls. A
timeline would need every call. Leave it for later.

### Files

| File | Holds |
| --- | --- |
| `src/trace/view/state.zig` | what is selected, sorted, filtered and open |
| `src/trace/view/update.zig` | how each event changes the state |
| `src/trace/view/draw.zig` | how the state looks in a `Region` |
| `src/trace/view/view.zig` | the session and the loop |

`update` and `draw` read no files and start no programs, so tests can run them
without a terminal.

Read the whole trace before the session starts. A 177 MB file took about 0.14 s
to read, so a loading screen can wait. If a read takes more than a second, show
the line in [Messages](#messages), and let Ctrl-C stop it.

The draw code reads no files. Load the source of a span before it is drawn.

Names and paths come from the trace file, so do not trust them. Remove control
characters before you copy text. Start the editor with a list of arguments, not
through a shell, and only for a file that exists inside the project.

Restore the terminal on every exit: normal, error, panic and signal.

The root file of `toolsx` needs `pub const panic = stdx.Io.Terminal.panic;`.
Without it, a crash can leave the terminal in a bad state.

### Steps

Each step ends with something that works.

| Step | Build | Done when |
| --- | --- | --- |
| 0 | Move the `stdx` pin, then part 1 of this plan | the report follows the terminal rules |
| 1 | Session, header, Spans tab, move, quit | you can scroll the spans, and the terminal is clean after |
| 2 | Details pane, sort, filter | you can find one span and read its facts |
| 3 | Call tree, Threads and Counters tabs | all facts of the report are in the view |
| 4 | Spread and slowest calls | you can tell a rare slow call from a slow span |
| 5 | Editor, copy, mouse, source view | you can go from a span to its code |

### Tests

- The exact text of a screen at 60, 80 and 120 columns.
- The same with no colour, and in ASCII.
- A pipe: no escape bytes.
- `NO_COLOR`, `CLICOLOR_FORCE` and `TERM=dumb`.
- The stream and exit code of each failure.
- Each key, from a list of events.
- A resize, and a window that is too small.
- An empty trace, a cut trace, a long name, a wide character and a control
  character.

## Idea: saved state

This is only an idea. It is not part of the steps above.

The view could keep its state, or use a shared folder in the project, such as
`./toolsx/trace/`. That folder could hold:

- the last tab, sort and filter, for each trace file;
- marks or notes on spans;
- the totals of earlier traces, to show what changed.

Comparing traces is still [not in this plan](#not-in-this-plan). Saved totals
would make it possible later.

Before we build this, choose the folder. `toolsx` now puts its files under
`.zig-cache/toolsx/`. That suits data that can be made again. Notes and history
that you want to keep need a folder that a cache clean does not remove, such as
`./toolsx/trace/`. Then decide if version control ignores it.

The view must work when the folder is missing, damaged or read-only. The report
does not read it. When it makes the folder for the first time, it says so.

## Decided

- `toolsx trace` opens the interactive view by default in a terminal. Pipes, CI
  and `--report` get the report.
- **Not yet.** The report stays the default for now.

Suggestion: while the view is built, open it with `--interactive`. Make it the
default after step 3, when it shows all the facts of the report. Change the rule
in `tui_rules.md` at the same time.

## Decisions to make

| Question | Suggestion | The other choice |
| --- | --- | --- |
| When does the `stdx` pin move? | Before part 1, to use its columns, tree and short text. | Do part 1 with the code in `toolsx`. |
| Is the source view part of step 5? | Only if the paths in a trace can be found. | Open the editor only. |

## Not in this plan

- Comparing two traces.
- Time limits for CI.
- A web or graphical viewer.
