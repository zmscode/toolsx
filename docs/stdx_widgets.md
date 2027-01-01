# Widgets to add to `stdx`

This is a work list for the [`stdx`](https://github.com/zmscode/stdx)
repository. It asks for the terminal parts that `toolsx` needs, so that
`toolsx` does not draw them itself. The looks come from
[tui_rules.md](tui_rules.md).

It was checked against `stdx` at commit `629014a2` on 2027-01-01. The code below
is a **sketch** of each API.
It has not been compiled. Each "How it looks" block is a drawing of the target,
not output from real code. It shows shape without colour.

## Contents

- [Rules for every widget](#rules-for-every-widget)
- [The list, in order](#the-list-in-order)
- [What `stdx` already has](#what-stdx-already-has)
- Reports and charts: [columns](#1-columns),
  [safe and short text](#2-safe-and-short-text), [bars](#3-bars),
  [tree](#4-tree), [live line](#5-live-line),
  [diverging bar](#6-diverging-bar), [histogram](#7-histogram),
  [range plot](#8-range-plot), [sparkline and bar fixes](#9-sparkline-and-bar-fixes)
- Full screen and charts: [keys and key hints](#10-keys-and-key-hints),
  [state message](#11-state-message), [line chart](#12-line-chart),
  [column chart](#13-column-chart), [heatmap](#14-heatmap),
  [timeline](#15-timeline), [icicle](#16-icicle)
- Text and output: [print a region](#17-print-a-region),
  [wrapped text](#18-wrapped-text), [fields](#19-fields),
  [marked list](#20-marked-list)
- Controls: [inline prompts](#21-inline-prompts), [choices](#22-choices),
  [filtered list](#23-filtered-list), [bigger tables](#24-bigger-tables),
  [scroll view](#25-scroll-view), [log buffer](#26-log-buffer),
  [text field extras](#27-text-field-extras), [toast](#28-toast),
  [inline view](#29-inline-view)
- [Looked at, and left out](#looked-at-and-left-out)
- [Where the ideas come from](#where-the-ideas-come-from)

## Rules for every widget

These follow what `stdx` already does.

- Take `target: anytype`: a `std.Io.Terminal` or a `Region`, through `Canvas`.
- On a terminal, write at the cursor, one line at a time. It must work in a pipe.
- Do not allocate. The caller owns all memory.
- Do not read the window size. Take a width.
- Take a `Style` for each part. Pick no colours that the caller cannot change.
- Offer an ASCII set of characters, as `Line` and `Fill` do.
- Show text from the caller safely: no control character reaches the terminal.
- Set a limit on each loop, and assert it.
- Use only `std`. Follow the `stdx` style guide and Australian spelling.
- Add the part to `terminal.md`, and add an entry to the changelog.

Test each one with exact output: plain, with colour, ASCII, width 0, width 1, no
data, one value, all values equal, very large values, a wide character and a
control character.

## What `stdx` already has

Don't build these again. The libraries below have them too.

| Need                        | In `stdx`                              |
| --------------------------- | -------------------------------------- |
| borders, titled rules       | `draw.writeBox`, `draw.Box`, `writeRule` |
| progress, spinner           | `writeProgressBar`, `draw.Spinner`      |
| sparkline                   | `writeSparkline`                       |
| list, table, scrollbar      | `writeList`, `writeTable`, `ListState`  |
| tabs, dialog, menu          | `Tabs`, `Dialog`, `Menu`                |
| one-line input, placeholder | `TextField`                            |
| long text, follow, numbers  | `TextView`, `StyledText`                 |
| focus, mouse targets        | `Focus`, `Hits`                          |
| split panes, popups         | `splitRows`, `Splitter`, `centred`       |
| themes, links               | `Theme`, `writeHyperlink`                |

## The list, in order

| #  | Part                    | When  | Used by              | Size   |
| -- | ----------------------- | ----- | -------------------- | ------ |
| 1  | columns                 | First | trace, bench         | medium |
| 2  | safe and short text     | First | every report         | small  |
| 3  | bars                    | First | trace, mutate        | small  |
| 4  | tree                    | First | trace, callgraph     | small  |
| 5  | live line               | First | bench, mutate        | medium |
| 17 | print a region          | First | reports, tests       | small  |
| 18 | wrapped text            | First | errors, help, boxes  | small  |
| 19 | fields                  | First | report headers       | small  |
| 6  | diverging bar           | Next  | bench compare        | small  |
| 7  | histogram               | Next  | bench                | medium |
| 8  | range plot              | Next  | bench                | medium |
| 9  | sparkline and bar fixes | Next  | bench, trace         | small  |
| 10 | keys and key hints      | Next  | prompts, full screen | medium |
| 21 | inline prompts          | Next  | init, bench --pick   | large  |
| 22 | choices                 | Next  | init, bench --pick   | medium |
| 23 | filtered list           | Next  | bench --pick         | medium |
| 29 | inline view             | Next  | bench, mutate        | large  |
| 11 | state message           | Later | full screen          | small  |
| 12 | line chart              | Later | bench history        | large  |
| 13 | column chart            | Later | full screen          | medium |
| 14 | heatmap                 | Later | mutate               | medium |
| 15 | timeline                | Later | trace                | large  |
| 16 | icicle                  | Later | trace                | large  |
| 20 | marked list             | Later | help, summaries      | small  |
| 24 | bigger tables           | Later | full screen          | large  |
| 25 | scroll view             | Later | full screen          | medium |
| 26 | log buffer              | Later | full screen          | small  |
| 27 | text field extras       | Later | prompts              | small  |
| 28 | toast                   | Later | full screen          | small  |

The rows are sorted by when to build them. The numbers are only names for the
sections below. Sizes are a rough guess. The "used by" column says where
`toolsx` would use a part. It is not a promise that the command will.

## 1. Columns

**Need.** `writeTable` takes only a `Region` and a `ListState`. A plain report
has neither, so `trace` lines up its own columns.

```zig
const table: draw.Columns = .{
    .widths = &.{ 18, 6, 10 },
    .alignments = &.{ .left, .right, .right },
    .gap = 2,
};
try table.header(terminal, &.{ "span", "self%", "self" });
try table.row(terminal, &.{
    .{ .text = "sort", .style = .{ .bold = true } },
    .{ .text = "66.6" },
    .{ .text = "404.4 ms" },
});
```

- One row at a time, like `draw.Box`.
- Measure with `textWidth`. Cut a long cell with part 2.
- Do not pad after the last column.
- Add `draw.fitWidths`: from the cells and a total width, give each column a
  width. Each column can be marked "drop first" for narrow windows.
- Tell the caller which columns were dropped, so it can say so.
- Give a style for each cell, so that one value can stand out.
- A cell holds text only. To put a bar in a row, give `row` a way to stop at a
  column and let the caller draw it.

How it looks:

```text
span              self%      self  count
sort               66.6  404.4 ms     60
sort all batches   26.2  158.7 ms      1
fill                7.2   43.6 ms     60

at a narrow width:
span              self%      self
sort               66.6  404.4 ms
1 column hidden: count
```

## 2. Safe and short text

**Need.** `writeStyled` does not remove control characters, and
`writeWithoutEscapes` removes only escape codes. Nothing cuts text to a width.

```zig
/// Writes text with each control character as `?`.
try stdx.Io.Terminal.writeSafe(writer, name);

/// Cuts at a character border, and marks the cut.
var buffer: [256]u8 = undefined;
const short = draw.truncate(&buffer, path, 40, .start); // …src/trace/report.zig
```

- Treat U+0000 to U+001F and U+007F to U+009F as control characters, as
  `screen/glyph.zig` already does.
- Replace bytes that are not UTF-8.
- `truncate` takes `.start`, `.middle` or `.end`, and an ASCII mark `..`.
- Never cut inside a wide or joined character.

How it looks:

```text
name in      evil\x1b[2Jname
written as   evil?[2Jname

cut .start   …rc/trace/report.zig
cut .middle  src/trac…/report.zig
cut .end     src/trace/report.zi…
```

## 3. Bars

**Need.** A ranked bar list is the most useful chart. Today the caller builds
each row, and a small value draws as an empty bar.

```zig
try draw.writeBars(terminal, &.{
    .{ .label = "sort", .value = 404.4, .text = "404.4 ms" },
    .{ .label = "batch", .value = 0.1, .text = "0.1 ms" },
}, .{ .width = 60, .fill = .line });
```

- Label, bar, value. One scale, from zero. `max` is optional.
- The caller sorts and formats. The widget does not know units.
- A value above zero shows at least the smallest mark.
- Optional style for one row, to mark the row that matters.
- When the width is too small, drop the bar and keep label and value.

How it looks:

```text
  sort              ━━━━━━━━━━━━━━━━━━━━━━━━━━━━ 404.4 ms
  sort all batches  ━━━━━━━━━━                   158.7 ms
  fill              ━━━                           43.6 ms
  batch             ╸                              0.1 ms
```

## 4. Tree

**Need.** `trace` and `callgraph` show nesting. Neither `stdx` nor `std` draws
the guides.

```zig
var tree: draw.Tree = .{ .line = .light };
// For each node, in the order that it shows:
try tree.guide(terminal, depth, is_last); // writes "│  └─ "
try terminal.writer.writeAll(name);
```

- The caller walks its own data. The widget keeps only which levels continue.
- A fixed limit on depth, such as 64, with a mark beyond it.
- ASCII guides: `|-` and `\`-`.
- Later, for a screen: open and closed nodes, on top of `ListState`, with an
  optional mark on each node. That also gives collapsible sections.

How it looks:

```text
batch
├─ sort
│  ├─ partition
│  └─ insert
└─ fill
sort all batches

ASCII:
batch
|- sort
`- fill
```

## 5. Live line

**Need.** `bench` and `mutate` redraw one line on stderr. Each must get the same
rules right. Today a long line in `bench` wraps and leaves rows behind.

```zig
var live: draw.LiveLine = .init(terminal, .{ .width = width, .is_enabled = is_tty });
try live.set("{s}  run {d}/{d}", .{ name, done, total });
try live.clear(); // before any other output
```

- Cut the text to one less than the width, so it never wraps.
- `set` writes `\r`, clears the row, writes and flushes.
- When not enabled, write nothing. The caller decides, and `TERM=dumb` counts.
- The caller decides how often. Do not read a clock.

How it looks:

```text
⠹ measure  parse  run 37/100  4.20 s elapsed, about 7.10 s left

when the window is narrow:
⠹ measure  parse  run 37/100  4.20 s el…
```

## 6. Diverging bar

**Need.** "Faster or slower than before" at a glance.

```zig
try draw.writeDivergingBar(terminal, -0.124, .{ .width = 29, .max = 0.25 });
```

- A centre line, with the bar to the left or the right.
- `max` is required, so that rows share a scale.
- Separate styles for each side. The caller writes the sign and the word.
- A value beyond `max` shows a mark at the end.

How it looks:

```text
  change from baseline   faster     0     slower
  parse     -12.4%         ━━━━━━━│                faster
  format    +21.4%                │━━━━━━━━━━━━    slower
  lint       +0.2%                │                within the noise
  build     +48.0%                  │━━━━━━━━━━━━━▶   slower
```

## 7. Histogram

**Need.** A mean hides two groups and outliers.

```zig
var counts: [16]u64 = undefined;
const bins = draw.bin(samples, &counts); // pure, no drawing
try draw.writeHistogram(terminal, bins, .{ .width = 60 });
```

- Keep the binning pure and apart from the drawing, so that tests can check it
  alone.
- The caller gives the number of bins, or a bin width.
- Bins have equal size. Empty bins show.
- Write the edge and the count of each bin. The caller formats the edge.

How it looks:

```text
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

## 8. Range plot

**Need.** To see if two sets of runs overlap.

```zig
try draw.writeRange(terminal, .{
    .min = 11.2, .low = 11.9, .middle = 12.3, .high = 12.8, .max = 14.0,
}, .{ .width = 44, .from = 10, .to = 20 });
try draw.writeAxis(terminal, .{ .width = 44, .from = 10, .to = 20 });
```

- `from` and `to` are required, so that rows share a scale.
- The middle mark stays visible when the box is one cell.
- `writeAxis` puts labels at round values and never lets two touch.

How it looks:

```text
  main              ├──▒▒┃▒▒────┤                             12.3 ms
  this change      ├─▒┃▒▒───┤                                 11.6 ms
  with cache              ├─────▒▒▒▒▒┃▒▒▒▒▒▒▒───────────┤     15.2 ms
               ┴────────┴───────┴────────┴───────┴────────┴
               10       12      14       16      18       20 ms
```

## 9. Sparkline and bar fixes

Small changes to parts that exist.

- `SparklineOptions.min`: values that are close together now look flat.
- A gap value, so that "missing" does not look like zero.
- A half cell for `Fill.line` (`╸`), so thin bars are more exact.
- `ProgressOptions.show_nonzero`: a fraction above 0 shows the smallest mark.

How it looks:

```text
without min   █████████   101 103 102 104 103 … look flat
with min      ▁▅▃█▅▁▃▅█
with a gap    ▁▅▃ ▅▁▃▅█

half cells    ━━━━━╸────   55%
small value   ╸─────────   <1%
```

## 10. Keys and key hints

**Need.** Keys that are written in the code and again in the help text drift
apart. Bubble Tea keeps each binding as data, and builds the help from it.

```zig
const bindings = [_]stdx.Io.Terminal.Binding(Action){
    .{ .action = .up, .keys = &.{ .up, .char('k') }, .show = "↑↓", .label = "move" },
    .{ .action = .quit, .keys = &.{.char('q')}, .show = "q", .label = "quit" },
};

const action = Terminal.findAction(Action, &bindings, key);
draw.writeHints(area, &bindings, .{}); // one line
draw.writeKeyHelp(popup, &bindings, .{}); // the full list, for "?"
```

- A binding can be switched off. It then does nothing and shows nowhere.

- One line. Drop hints from the end when space runs out, but keep the last one,
  which is usually "quit" or "help".
- Name each hint for `Hits`, so that a click works.

How it looks:

```text
↑↓ move   enter open   / filter   ? keys   q quit

narrow:
↑↓ move   enter open   q quit

╭─ keys ─────────────────────╮
│ ↑↓  k j   move             │
│ enter     open             │
│ /         filter           │
│ esc       back             │
│ q         quit             │
╰────────────────────────────╯
```

## 11. State message

```zig
draw.writeMessage(area, &.{
    "No spans match \"prase\".",
    "Press Esc to clear the filter.",
}, .{});
```

- Centred lines, for empty, loading, error and too small.
- It must still show something in a very small region.

How it looks:

```text
╭────────────────────────────────────────╮
│                                        │
│       No spans match "prase".          │
│    Press Esc to clear the filter.      │
│                                        │
╰────────────────────────────────────────╯
```

## 12. Line chart

```zig
draw.writeLineChart(area, &.{ .{ .values = times, .style = accent } }, .{
    .min = 11, .max = 16, .marks = .braille,
});
```

- Braille gives 2 by 4 dots in a cell. Also offer `.ascii`.
- At most a few series. One y axis only.
- When there are more values than columns, keep the smallest and largest of each
  column, so that spikes stay.
- A cursor: given a column, return its value, for a details line.
- A shared dot canvas can serve other plots later.

How it looks:

```text
    16 ms ┤
          ┤            ⣶                 ⢀⣀⣀⣤⣠⣤⢤⡤⣄⣀⣀    ⢀⣀⣀
  13.5 ms ┤            ⣿             ⢸⠛⠉⠉⠉⠉        ⠈⠉⠉⠉⠉⠉⠉
          ┤⣀⣠⢤⡤⠤⣤⢤⣀⣀⡀  ⣿ ⣀⢀⣀⣀⡤⠤⣤⢤⣤⣀⡀⣀⢸
    11 ms ┤        ⠉⠉⠉⠉⠉⠉⠉⠉        ⠉⠉⠉
          └────────────────────────────────────────────────
           95 commits ago                         now
```

## 13. Column chart

- Vertical bars in eighths (`▁▂▃▄▅▆▇█`), from zero.
- Bottom labels only when they fit.
- Takes a `Region`, and uses its height.

How it looks:

```text
  14 ┤             ██ ▁▁
     │          ▅▅ ██ ██
     │       ▃▃ ██ ██ ██ ██ ▁▁
     │ ▅▅ ▇▇ ██ ██ ██ ██ ██ ██ ▅▅ ▂▂
   0 └──────────────────────────────
       1  2  3  4  5  6  7  8  9  10  ms
```

## 14. Heatmap

```zig
draw.writeHeatmap(area, values, .{
    .columns = 6, .row_labels = files, .column_labels = kinds,
    .steps = &.{ 1, 3, 6, 10 },
});
```

- Shades `░▒▓█` by default, so it works with no colour.
- The caller gives the step limits. Write the key from the same limits.
- Optional numbers in the cells.

How it looks:

```text
          cmp   math  bool  loop  ret   call
  config   ·     ·    ░░     ·     ·     ·
  lint    ░░    ▒▒    ▒▒    ██    ▓▓    ░░
  mutate   ·     ·     ·    ░░     ·    ▒▒
  trace   ▓▓     ·    ░░     ·     ·     ·

  · 0    ░ 1-2    ▒ 3-5    ▓ 6-9    █ 10 or more
```

## 15. Timeline

- Rows are lanes, such as threads. Items are a start, an end and a kind.
- The caller gives the window of time, so that it can zoom and scroll.
- Each kind has a character and a style.
- A short item still shows one cell. Say how much time a cell is.
- Bound the work by the width, not only by the number of items.

How it looks:

```text
  main     ▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒▒
  worker 1 ░████░░████░░████░░████░░████░░████░░████░░████░░████░░█
  worker 2 ░█████░█████░█████░█████░█████░█████░█████░█████░█████··
  worker 3 ·░█████░█████░█████░█████░█████░█████░█████░█████·······
           0 ms                    79 ms                     159 ms

  █ sort   ░ fill   ▒ sort all batches   · idle
```

## 16. Icicle

- Nodes have a depth, a start and a width, given by the caller.
- One row per depth. Write a label only when it fits.
- Return which node is at a cell, for focus and clicks.
- Merge nodes that are thinner than one cell, and mark that.

How it looks:

```text
  [ all spans  606.8 ms                                          ]
  [ batch 73.8%                                 ][               ]
  [ sort 66.6%                             ][   ]
```

## 17. Print a region

**Need.** `writeTable` and every later chart that takes a `Region` work only in a
full screen. A `Screen` can write plain text with `writeText`, but without
styles.

```zig
var screen: stdx.Io.Terminal.Screen = try .init(gpa, .{ .rows = 12, .columns = 80 });
defer screen.deinit(gpa);
draw.writeTable(screen.area(), rows, &state, options);
try screen.writeLines(terminal); // styles by mode, no cursor moves
```

- Write plain lines with style codes only. No cursor or screen codes.
- Trim empty space at the end of lines and at the bottom.
- This gives reports every screen widget, and places blocks side by side, as Lip
  Gloss does with "join".
- Tests can compare the same lines.
- The `init` call above is a sketch. Check the real one.

How it looks:

```text
── spans ─────────────────────     ── threads ───────────
  span           self                main      100.0%
  sort       404.4 ms                worker 1   99.9%
  fill        43.6 ms                worker 2   95.1%
```

## 18. Wrapped text

**Need.** `screen/wrap.zig` already cuts text into lines, but it is not public.
Errors, help and boxes all need it.

```zig
var lines: stdx.Io.Terminal.Lines = .{ .text = message, .width = width - 2 };
while (lines.next()) |line| try terminal.writer.print("  {s}\n", .{line});
```

- Export `Lines`.
- Add a hanging indent for lists and fields.
- Let `draw.Box` wrap a long row as an option.

How it looks:

```text
  error: cannot read trace.json: the file is not a
  trace. Make one with stdx.trace, then run the
  command again.
```

## 19. Fields

**Need.** Report headers and summaries are pairs of a name and a value.

```zig
try draw.writeFields(terminal, &.{
    .{ .name = "elapsed", .value = "158.7 ms" },
    .{ .name = "threads", .value = "4, 3.8 busy on average" },
}, .{ .indent = 2 });
```

- Line up the values after the longest name.
- Wrap a long value under itself.

How it looks:

```text
  elapsed  158.7 ms
  threads  4, 3.8 busy on average
  file     /Volumes/Code/zig/stdx/
           trace.json
```

## 20. Marked list

For static lists: bullets, numbers, or a mark that the caller gives, with nesting
and a hanging indent. Lip Gloss calls the marks "enumerators".

How it looks:

```text
• ran lint
• ran the tests
  1. unit
  2. docs, which takes the longest and so wraps
     under its own text
```

## 21. Inline prompts

**Need.** A question in the middle of a command, without a full screen. `stdx`
has raw mode and key input, but each program must build the prompt.

```zig
const ok = try stdx.Io.Terminal.prompt.confirm(io, "Remove 3 files?", .{ .default = false });
const index = try stdx.Io.Terminal.prompt.select(io, "Compare with", commits, .{});
```

- Draw below the cursor. Leave one line with the answer when done.
- Fail with a clear error when there is no terminal. Never wait on a pipe.
- Ctrl-C and Esc cancel and restore the terminal.
- Confirm, select, multi-select, text and password.
- Write to stderr, so stdout stays clean.

How it looks:

```text
? Remove 3 files? (y/N) █

? Compare with
> 23b5ba0  Add a reader for the docs
  04b09dd  Finish calls through a value
  bf62a66  Add trace, docs --check
  ↑↓ move   enter choose   esc cancel

after the answer, one line stays:
✓ Compare with  04b09dd
```

## 22. Choices

Checkbox, radio group and multi-select, for prompts and screens. One state type:
a `ListState` and a set of chosen items that the caller owns.

- Space toggles, Enter accepts.
- Marks must work with no colour: `[x]`, `( )`.
- A disabled item shows why.

How it looks:

```text
Rules to turn on
> [x] formatting
  [x] long_functions
  [ ] index_names
  [-] minmax_prefix      needs Zig 0.18
  space toggle   enter accept

Level
  (•) reject
  ( ) warn
```

## 23. Filtered list

A list with a filter line, as in Bubbles and fuzzy pickers.

- A pure function fills a caller's buffer with the matching indices.
- Start with plain substring match. Rank by fuzzy score later.
- Mark the matched characters, show "3 of 40", and keep the selected item while
  the filter changes.

How it looks:

```text
/ trac█                              3 of 40
> src/trace/trace.zig
  src/trace/report.zig
  src/trace/stats.zig
```

## 24. Bigger tables

Add to `writeTable`, as Textual's data table does:

- sorting, with the sort column marked in the header;
- sideways scroll, with the first column fixed;
- selection of a cell, not only a row;
- rows from a callback, so that the caller formats only the visible ones.

How it looks:

```text
span              self ▼     total   count
sort            404.4 ms  404.4 ms      60
sort all batch… 158.7 ms [158.7 ms]     1
fill             43.6 ms   43.6 ms      60
                              ◀ 2 more columns ▶
```

## 25. Scroll view

`TextView` scrolls text. This scrolls anything: draw into a buffer that is taller
or wider than the region, show a part, and draw scrollbars.

How it looks:

```text
┌──────────────────────────┐
│ row 41                   █
│ row 42                   █
│ row 43                   │
│ row 44                   │
└───████───────────────────┘
```

## 26. Log buffer

A fixed-size ring of lines with a level, for `TextView` with follow. Old lines
drop out, and the view says how many. A filter by level or text.

How it looks:

```text
12:04:01  info   build started
12:04:07  warn   cache is cold
12:04:09  error  step "test" failed
── 240 older lines dropped ──   filter: all   follow
```

## 27. Text field extras

- A mask, for passwords. Never copy masked text to the clipboard.
- A check function, with its message under the field.
- Suggestions: show the rest of a match dimmed, and Tab accepts it.

How it looks:

```text
Token    ••••••••••••█

Top      12x█
         error: give a whole number

Command  tra█ce                  tab accepts
```

## 28. Toast

A short message in a corner that goes away. The caller passes the time in, so
the widget reads no clock. Never use it for an error that needs action.

How it looks:

```text
                              ╭───────────────────────╮
                              │ Copied trace.zig:75   │
                              ╰───────────────────────╯
```

## 29. Inline view

**Need.** Several live lines, such as one for each running job, with finished
lines scrolling above. Bubble Tea and Ratatui can both do this. A `Session` now
always uses the alternate screen.

- A `Session` option for a view of a few rows at the cursor.
- `session.printAbove(...)` adds lines that stay in the scrollback.
- Redraw only changed cells, and handle a resize.
- On exit, leave or remove the view.
- Build part 5 first. It covers the one-line case with much less code.

How it looks:

```text
✓ lint     0.4 s                   <- stays in scrollback
✓ format   1.1 s
⠹ test     parse_test   12 of 40   <- live rows
⠼ mutate   trace.zig     3 of 88
  2 running, 2 done
```

## Looked at, and left out

| Idea                                   | Why not now                           |
| -------------------------------------- | ------------------------------------- |
| an app framework, as Bubble Tea is     | `stdx` gives parts, the program loops |
| a style language, as Textual's CSS     | `Style` and `Theme` are enough        |
| margins and style inheritance          | layout splits and plain structs do it |
| components with hooks, as ratatui-kit  | a different design from `stdx`        |
| multi-line text editor                 | nothing in `toolsx` needs it          |
| file and directory picker              | build it from parts 4 and 23          |
| command palette                        | part 23 in a dialog                   |
| calendar, pie chart, big digits        | no use here                           |
| images, QR codes, 3D, shader effects   | no use here                           |
| Markdown viewer, code highlighting     | large, and better as its own package  |

## Where the ideas come from

| Library                                                                  | What to study                              |
| ------------------------------------------------------------------------ | ------------------------------------------ |
| [Bubble Tea](https://github.com/charmbracelet/bubbletea) and [Bubbles](https://github.com/charmbracelet/bubbles) | inline views, keys, list, prompts |
| [Lip Gloss](https://github.com/charmbracelet/lipgloss)                   | tables, trees, joining blocks, wrapping    |
| [Textual](https://github.com/textualize/textual/)                        | data table, log, choices, toast, testing   |
| [Ratatui](https://ratatui.rs/)                                           | constraints, charts, buffers               |
| [ratatui-kit](https://yexiyue.github.io/ratatui-kit/examples/)           | modals, select, virtual list, tree select  |
| [awesome-ratatui](https://github.com/ratatui/awesome-ratatui)            | popups, fuzzy pickers, log and plot widgets |

Take the ideas, not the code. Check the licence before you copy anything.

## Not for `stdx`

These stay in `toolsx`:

- words and layouts of a command, such as "self time" or "mutants";
- number and time formats that only one command uses;
- a whole application with its loop and state. The `stdx` guide says that a full
  interface does not belong there;
- image charts through terminal graphics. Text charts work in more places.
