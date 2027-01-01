# `toolsx` Style Guide

Use this guide for all new code. Some older code does not obey all of the rules.

This guide follows the [style guide of `stdx`](https://github.com/zmscode/stdx/blob/main/docs/style.md).
If this guide has no rule, obey the Zig
[style guide](https://ziglang.org/documentation/master/#Style-Guide). If that
guide also has no rule, do what `std` does.

## What belongs in `toolsx`

Add a tool or a feature only if all of these are true:

1. `zig` does not do the same work. Read the help of the pinned Zig version first.
2. More than one project can use it.
3. It needs no change to the project that it reads.
4. It depends only on `std` and `stdx`.

Put code that a library can use in `stdx`. `stdx` must not depend on `toolsx`.

## Naming

1. Use the case that Zig's style guide gives:

    | What                                  | Case         | Example              |
    | ------------------------------------- | ------------ | -------------------- |
    | type, or function that returns a type | `TitleCase`  | `Context`, `Progress`  |
    | other function                        | `camelCase`  | `findRoot`           |
    | variable, field, constant, namespace  | `snake_case` | `time_max_ms`        |
    | error                                 | `TitleCase`  | `error.Reported`     |

2. Make each name unambiguous. A long name is acceptable.
3. Do not repeat the namespace: `lint.Config`, not `lint.LintConfig`.
4. Put units and bounds last: `memory_megabytes_max`, `caught_mutants_percent_min`.
5. Do not name an index as a count or a size: `item_count`, `item_index`.
6. Do not use a keyword as a name, so that no name needs `@"..."`.

## Files and layout

1. Make one directory in `src/` for each tool. Put its test files in a `tests/`
   directory. The `tests` tool is the exception: `src/tests/` holds the tool and
   its test files. It also holds the test files of the files in `src/`.
2. Put the `.tools` section of a tool in its `config.zig`.
3. Keep the path from arguments to a tool in `commands.zig`.
4. Keep `main.zig` small: it reads the global options and selects the command.
5. If a file is one type, give it the name of the type. If a file is a set of
   declarations, use `snake_case`.

## Commands

1. Parse flags with `stdx.flags`.
2. Return 0 when the command passes, 1 when it fails and 2 for wrong arguments.
3. When you write the message of a failure yourself, return `error.Reported`.
4. Tell in the message what is wrong, and what the user can do.
5. Do not use `std.debug.print` outside a test. Use `std.log` or a writer.
6. Colour text by its role, with `style.zig`. The text must be clear without colour.
7. Do not change the source files of a project. Write work files and output in
   `.zig-cache` or `zig-out`. `toolsx init` is the exception, because it makes
   `toolsx.zon`.

## Settings

1. A setting that stays the same between runs goes in `toolsx.zon`.
2. A choice for one run is a flag.
3. Give a setting a name that tells what it does, although the name is long.
4. `null` means that the tool selects the value.
5. When you add a setting, also add it to the template in `config.zig`.
6. When `check` can change a setting, add it to the `Override` of the tool.

## Documentation

### Modules and files

1. Start each file with a `//!` comment.
2. In the first line, tell what the file is for. Use one sentence.
3. Give each tool an overview in `<tool>.md`, beside its root file
   (`src/lint/lint.md`). Tell what the tool does, how to run it, its settings
   and its limits.
4. When a command or a setting changes, change the overview and `README.md`.
5. Add each change that a user can see to `CHANGELOG.md`.

### Declarations

1. Give each public declaration a `///` comment. This includes fields and enum
   tags.
2. Put a `///` comment on each parameter of a public function when the name and
   the type are not sufficient.
3. In the first line, tell what the item does or holds. Use simple words.
4. Give the facts that the types do not show:
    - units
    - ownership and lifetime
    - errors and limits
    - blocking behaviour
5. Explain why, not what.

To check the comments, run `toolsx docs --check`.

## Writing

Write all documentation, doc comments and messages in Simplified Technical
English. Use the [asd-ste100 skill](https://github.com/danyuchn/asd-ste100-skill).

1. Use the active voice and simple tenses.
2. Give one instruction in each sentence.
3. Use a maximum of 20 words for an instruction and 25 words for a description.
4. Do not use semicolons or phrasal verbs.
5. Use one word for one thing. Do not change between synonyms.
6. Keep words such as "can" and "may" when the fact is not certain.

To check a file, run the linter from a copy of the skill:

```bash
python3 ~/.claude/skills/asd-ste100/scripts/ste-lint.py docs/style.md
```

## API design

1. Pass `Allocator` and `Io` as parameters. Do not hide globals, clocks or threads.
2. Separate pure code from code that reads the system, so that a test can call it.
3. Set a limit on each read, list and loop that input controls. This includes the
   output of a program that a tool runs.
4. Use an enum, not a `bool`, when a `bool` makes the call unclear.

## Errors

1. Return an error or an exit code for bad input. Do not panic.
2. In a `switch` on an error set from `std`, `else` is permitted. Give the reason
   in a `lint:allow` comment.
3. Add a comment with the reason to each `catch {}` and `catch unreachable`.

## Assertions

1. Assert only the conditions that a bug can break.
2. If a check costs more than the work, run it only in safe builds.

## Control flow

1. Use a maximum of 60 lines for a function.
2. In a `switch` on a `toolsx` enum, list each tag. Do not use `else`.
3. Use a maximum of three branches in an `if` chain.
4. Give each loop a visible limit. A reader must see from the condition what
   ends the loop.
5. Do not write `while (true)`. Write the end in the condition instead:
    - a range, when the number of turns has a maximum: `for (0..turns_max)`
    - an optional, when each turn takes the next item: `while (queue.take()) |item|`
    - the state that ends the loop: `while (passed == null)`

    This also applies to a loop that runs until the program stops or a task is
    cancelled: `while (server.accept(io)) |stream|`. Do not hide the same loop
    behind a flag that never changes.

## Tests

1. Put each test in a `_test.zig` file in a `tests/` directory. Do not put a test
   in a source file. One exception is permitted: a `test {}` block that only
   imports test files.
2. Test behaviour, not implementation details.
3. Test each failure path with `expectError`.
4. Use `std.testing.allocator` to test code that allocates memory.
5. Do not pass `-fno-llvm` or `-fincremental` to Zig. Refer to `AGENTS.md`.

## Before you commit

Run these commands:

```bash
zig build test && zig build run -- check
```

`toolsx lint` checks some of these rules. Refer to [lint.md](../src/lint/lint.md).
Each exception must have a reason: `// lint:allow <rule>: <reason>`.
