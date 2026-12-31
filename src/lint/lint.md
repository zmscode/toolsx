# lint

Checks Zig source against the rules in `.tools.lint` of `toolsx.zon`. A
project with no rules there gets `default_rules` in [lint.zig](lint.zig). The
linter reads syntax only and knows no types.

```bash
toolsx lint
```

To check some paths in place of `included_paths`:

```bash
toolsx lint src/zon
```

It exits with 1 when a `.reject` rule is broken or a file does not parse.

## The files

The tool checks the paths that you give. Without paths, it checks `included_paths`
of the config, or the `.zig` files of the `.paths` in `build.zig.zon`.

## Config file

```bash
toolsx init
```

This makes `toolsx.zon`, with the rules in `.tools.lint`. It does not replace
a file. A section with no `.rules` keeps the default rules. In a `.rules`
list, a rule that is left out is `.allow`. To use a different file, add
`--config=<file>`. It has the same form as `toolsx.zon`.

The tool leaves out the `excluded_paths` of `.project`. It also leaves out
`build.zig` (but for the `formatting` rule), unless `.lint_build_file` is `true`, `included_paths` names it, or you
give its path.

## Rules

| Rule              | Finds                                                                     | Setting            |
| ----------------- | ------------------------------------------------------------------------- | ------------------ |
| `formatting`      | A file that `zig fmt` changes. It changes no file                         |                    |
| `long_functions`  | A function over the limit. Functions that return a `type` are not counted | `line_count_max` (60) |
| `abbreviations`   | A declared name on the banned list                                        | `banned_names`        |
| `debug_print`     | `std.debug.print` outside a test                                          |                    |
| `if_chains`       | An `if` chain with too many branches                                      | `branch_count_max` (3) |
| `switch_else`     | `else` in a `switch` whose other prongs are all `.tag`                    |                    |
| `minmax_prefix`   | A name that starts with `min_` or `max_`                                  |                    |
| `unbounded_loops` | `while (true)` and `.unlimited`                                           |                    |
| `index_names`     | A range capture named as a count or size                                  |                    |

## Levels

| Level     | Effect                                                                         |
| --------- | ------------------------------------------------------------------------------ |
| `.allow`  | Not checked. A rule that is left out is `.allow`                               |
| `.warn`   | Printed                                                                        |
| `.reject` | Printed, and the check fails                                                   |
| `.log`    | Written to `log_file_path` (`zig-out/lint.log`), as a ZON list if it ends in `.zon` |

## An exception

Put this on the line, or the line above. The reason is required.

```zig
// lint:allow switch_else: every other error goes to the caller
```
