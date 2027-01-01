# Plan: a better `callgraph` for the terminal

Status, 2027-01-01: nothing here is built yet.

This plan has two parts. [Part 1](#part-1-fix-the-commands) fixes the commands
that exist. [Part 2](#part-2-an-interactive-browser) is an early plan for an
interactive browser.

The older [callgraph-plan.md](callgraph-plan.md) covers the engine: the compiler,
the graph, speed and new Zig versions. This plan covers only what a person sees
and types. The rules come from [tui_rules.md](tui_rules.md) and the
[Command Line Interface Guidelines](https://clig.dev/) (clig.dev).

## What is wrong today

These come from runs on `toolsx` and `stdx`.

| Problem | Example |
| ------- | ------- |
| A short name fails after a `/` | `bench.run` is not found, `bench/bench.run` is |
| "Near names" are far off | for `bench.run` it offers `truncate` |
| Long answers hide the facts | `--callers=BoundedWriter.drain` prints 1,014 lines |
| Two counts seem to disagree | 134 callers in the summary, about 1,060 lines in `--callers` |
| Cuts are silent | `--callees` stops at depth 1 and does not say so |
| Help says little | no flag has a description, and there are no examples |

## Part 1: fix the commands

Each step can be one commit. Do them in this order.

### Step 1: correct answers

| Change | Where | Done when |
| ------ | ----- | --------- |
| A short name can follow `.` or `/` | `isEndOf` in [report.zig](../src/callgraph/report.zig) | `bench.run` finds `bench/bench.run`, also in `allowed_cycles` |
| Better near names | `isNear` in the same file | a name does not match only because it is inside a word |
| A clear `--path` error | [commands.zig](../src/commands.zig) | `--path=a` says that it needs `from,to` |
| No silent flags | the same file | `--depth` with a question that ignores it gives a warning |
| Warnings go to stderr | [report.zig](../src/callgraph/report.zig) | the `incomplete:` and `note:` lines start with `warning:` and are not on stdout |

The `--path` error puts the fix last, and returns 2:

```
error: --path=a is one name. Give --path=<from>,<to>.
```

`--depth` only warns, because an error would break a script that works today.
Exit codes do not change.

### Step 2: shorter, honest answers

- **Calls through a value.** Show certain callers first. Then one line, with
  the real count: `<n> more may call. Show them with --may-call.`
- **Counts.** Label both kinds, in the summary and in `--callers`.
- **Cuts.** Say when a deeper level exists. Mark a repeated function with
  `(shown above)`.
- **No path.** Name both ends. Say if there is a path the other way.

`--may-call` is a new flag, with the same words as the label. JSON and DOT keep
every edge.

### Step 3: layout

- **Shape:** as part 4 of the terminal rules says. First what ran, then the
  totals, then the answer in one sentence, then the evidence, biggest first.
  Warnings come last.
- **Summary:** no zero counts. Name the next command only when it helps.
- **Callers and callees:** the count first. Then one row for each function, in
  file order. Every row keeps its full `path:line`, so that an editor, a search
  or an agent can use one line alone.
- **Unused:** the same rows, in file order.
- **Trees:** guide lines for a depth above 1.
- **Cycles:** short names. No "one way round" for a function that only calls
  itself.
- **Width:** read the size of the window. A pipe gets a fixed width. Cut names at
  the end, with a mark. Never cut a `path:line`. Say what a narrow window
  hides.
- **No Unicode:** guide lines and the cut mark have ASCII forms, such as `|-`
  and `..`. Use them when `TERM` is `dumb`.
- **Links:** make each place clickable, with `writeFileUri`. A pipe gets plain
  text, with no escape codes.
- **Safety:** remove control characters from names and paths, also U+0080 to
  U+009F. `writeClean` in [trace/report.zig](../src/trace/report.zig) misses
  those. We did not test whether a test name can carry an escape code.

### Step 4: help and documents

- Start the help with examples. Then put the common flags first.
- Give each flag a text. `stdx.flags` supports this with `pub const flags`.
- Fit the help in 80 columns.
- Link to the guide, [callgraph.md](../src/callgraph/callgraph.md), from the
  help, and update it.
- Add the open items to part 13 of [tui_rules.md](tui_rules.md). Add a rule
  there for long lists: a default limit, and a line that says what is left out.

### Tests for part 1

- Exact text with no colour, at 60, 80 and 120 columns.
- A pipe has no escape bytes.
- `NO_COLOR`, `CLICOLOR_FORCE` and `TERM=dumb`.
- A long name, a wide character, a control character and an empty result.
- The stream and the exit code of each failure.

## Part 2: an interactive browser

### Why

A person who explores a graph asks many questions in a row. Today each question
builds the project again, which takes about 2 s on `toolsx` and 6 s on `stdx`,
and needs the whole function name again. A browser builds once. Then each answer
comes at once, and you pick names from a list.

### The commands stay

Give the browser its own command, `toolsx callgraph browse`, as part 10 of the
terminal rules asks. `callgraph` has only flags today, so check first that the
parser can take this word beside them. Do not remove the static commands:

- an AI agent, a script and CI cannot use a full screen;
- `--format=json` and `--format=dot` are a promise to other programs;
- every fact in the browser must also be in a normal command.

So Part 1 is still needed.

Check for a terminal before the build, so that the failure is quick. Without one,
or with `TERM=dumb`, write this to stderr and return 1:

```
error: browse needs a terminal. Use toolsx callgraph --callers=<name>.
```

### Design

This is a drawing, not output from a program.

![A design for the callgraph browser](images/callgraph-browse.svg)

| Part | What it does |
| ---- | ------------ |
| Function list, left | all functions, most callers first, with a filter |
| Callers and callees, top right | two tabs. Each row is a function and its `path:line` |
| Source, bottom right | the code of the selected function |
| Key line, bottom | what you can press now |

The selected row has a `>` mark, so it shows with no colour. When `may call`
rows are hidden, the tab says how many. Below 80 columns, show one pane at a
time. Enter opens the next pane and Esc goes back.

| Key | Action |
| --- | ------ |
| arrows, `j` `k` | move |
| Tab, Shift-Tab | next or previous pane |
| Enter | open: go to the callers, or make that caller the subject |
| Esc | back one step. It does not quit from the top |
| right, left | open or close a level of the tree |
| `e` | edit the place in your editor |
| `/` | filter |
| `m` | show or hide `may call` |
| `c`, `u` | cycles, unused |
| `p` | path from the subject to another function |
| `r` | build again |
| `?` | all keys |
| `q` | quit |
| Ctrl-C | quit or cancel, always |

The letter keys do nothing while you type a filter. Pasted text is only text.
The mouse is extra: each action has a key.

### States

Each state says what happened and what to press.

| State | The screen says |
| ----- | --------------- |
| empty | `No function matches "prnt". Press Esc to clear the filter.` |
| loading | `Building. Press Esc to cancel.` |
| error | `The build failed.` Then its first errors, and `Press r to try again, or q to quit.` |
| no editor | `Set VISUAL or EDITOR to use e.` |
| too small | `Window too small. Need 60x15, have 48x12. Press q to quit.` |

An answer from a build with a failed step shows `warning: incomplete` at the top
all the time.

### One limit to know first

The graph has the line where each function **starts**. It does not have the line
of each call. So the browser can open a caller, but not the exact call.

A first version can mark lines that have the name of the target. This is a guess,
and the screen must say so. Exact call lines need the reader to keep the line of
each call from AIR, which is work in the engine.

### What `stdx` gives

Checked in the local `stdx` at `0956a193`. The pin of `toolsx`, `f37c4b15`,
is older: its widget files are in other places. Check that each part builds with
the pin before you start.

| Need | In `stdx.Io.Terminal` |
| ---- | ---------------------- |
| start, stop, resize, restore | `Session`, `panic` |
| draw only what changed | `Screen`, `Region` |
| panes | `splitRows`, `splitColumns`, `Splitter` |
| lists with their own row style | `ListState`, `draw.listRows` |
| tables | `draw.writeTable` |
| tabs, popups, menus | `Tabs`, `Dialog`, `Menu` |
| filter input | `TextField` |
| source view with line numbers | `TextView` |
| which pane has the keys, mouse | `Focus`, `Hits` |
| open an editor and come back | `Session.runProgram` |
| wake the screen when a task ends | `Session.wake` |

`Screen` replaces control characters with spaces, so names from the code cannot
move the cursor.

[examples/browse.zig](https://github.com/zmscode/stdx/blob/main/examples/browse.zig)
in `stdx` is a file browser with most of these parts. Start from its shape.

### What is missing

From [stdx_widgets.md](stdx_widgets.md):

| Part | Number there | Needed for | Until then |
| ---- | ------------ | ---------- | ---------- |
| tree | 4 | callers of callers | draw guide lines in `toolsx` |
| key hints | 10 | the key line | print a fixed line |
| filtered list | 23 | the function list | `TextField` and a match function |
| safe and short text | 2 | cut long names | cut in `toolsx` |
| print a region | 17 | nothing here | tests can use `Screen.writeText` |

Nothing blocks the first version. The tree is the best one to add to `stdx`,
because the static commands need it too.

### Code shape

Keep input, state and drawing apart.

| File | Holds | Touches the terminal |
| ---- | ----- | -------------------- |
| `src/callgraph/query.zig` | callers, callees, path, cycles, as data | no |
| `src/callgraph/browse/state.zig` | the selection, and one step for each key | no |
| `src/callgraph/browse/view.zig` | draws the state into a `Region`. It reads no files | draws only |
| `src/callgraph/browse/run.zig` | the session, the source files, the editor, the rebuild | yes |

`query.zig` is the important one. Today `report.zig` finds an answer and writes
it in one pass. Move the finding out, so that the commands and the browser give
the same answers.

Two things to watch:

- Build the graph and its reverse once. Do not build them for each key.
- Give each frame its own arena, and reset it. The commands never free memory,
  and a browser that does the same grows all the time.

### Stages

| Stage | What you get | Done when |
| ----- | ------------ | --------- |
| 0 | `query.zig`, with no change in output | the tests of the commands still pass |
| 1 | list, filter, callers, callees, edit, the states | you can walk `toolsx` without typing a name in full |
| 2 | source pane and tree levels | you can follow three levels and come back |
| 3 | `may call` switch, cycles, unused, path | each static question has a view |
| 4 | rebuild with `r`, mouse, themes | an edit shows without a restart |

Build once before the session starts. The output of the build and its progress
line then work as they do today, and Ctrl-C stops the run.

A rebuild is slow work, so it runs in a task, and Esc cancels it. The task must
keep the output of the compiler and not print it, because the screen is in use.
Check that the build and its child processes can be cancelled. The selection
stays on the same function when the new graph arrives.

### Tests

- A key sequence gives the expected state. This needs no terminal.
- Draw into a `Screen` of a fixed size, and compare the text from `writeText`.
- Test 60x15, 80x24 and 120x40, an empty graph and a very long name.
- A resize, a window below the limit and each state in the table above.
- Check by hand that quit, Ctrl-C, an error, a panic and a signal each restore
  the terminal.

## Open questions

1. Must `toolsx callgraph` with no flags open the browser on a terminal? This
   plan says no, because it changes what a command does today.
2. Is the editor from `VISUAL` or `EDITOR` enough, or must `toolsx.zon` name one?
3. Must the browser be a general one, which `trace` can use later? This plan says
   not yet. Build one, then see what repeats.
