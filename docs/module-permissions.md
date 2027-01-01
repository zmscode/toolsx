# Module permissions

_Written 2027-01-01, with Zig 0.17.1. A report on `module structure` in
[ideas.md](ideas.md). Nothing here is built._

## The idea

A project says which of its areas can use which module. Code that breaks a rule
is reported or does not build. An example of a rule: the parser can use memory and
text functions, but it cannot read files or start processes.

## Recommendation

The idea is good, but no project needs it yet. Of the projects in `~/Code/zig`,
only `toolsx` depends on `stdx`, and it uses very little of it.

If you want it, build a `lint` rule for names, `std` included. Do not build a new
compile step. If you have no rule that you want to write today, wait.

## Benefits

- **The design of a project is written down and checked.** Today a rule such as
  "the core does no I/O" is only in the head of the developer.
- **Mistakes show early.** An agent or a new contributor who reaches for
  `std.process` in the parser learns it at once.
- **Review is easier.** A change to what an area can do is a change to
  `toolsx.zon`, which a reader sees.
- **Code stays easy to test.** An area that cannot open files takes its input as
  a parameter.

## Two designs

### A. A lint rule

`toolsx lint` reads each file and reports a name that its area cannot use.

```zig
.imports = .{ .level = .reject, .areas = .{
    .{ .path = "src/parser", .may_use = .{ "std.mem", "stdx.fmt" } },
} },
```

| Pros                                                | Cons                                  |
| --------------------------------------------------- | ------------------------------------- |
| The project does not change                         | It does not stop `zig build`          |
| An area is any directory or file                    | It reads names and knows no types     |
| Covers `std`, `stdx` and the files of the project   | A person who wants to get past it can |
| Levels and `lint:allow` work as for each other rule | It must follow aliases                |

### B. A restricted `stdx` for each module

`build.zig` gives each module its own small `stdx` that has only the permitted
parts:

```zig
// The `stdx` that `core` sees.
pub const fmt = @import("full").fmt;
```

| Pros                                | Cons                                                      |
| ----------------------------------- | --------------------------------------------------------- |
| The compiler enforces it            | An area must be a `build.zig` module                      |
| Needs no checker                    | Controls a package such as `stdx`, not the parts of `std` |
| Aliases cannot get past it          | Each project writes the wiring, or calls a helper         |
| Types stay the same between modules | `toolsx.zon` is not the natural place for the rules       |

## Issues to solve

### Design A

1. **Indirect use.** `parser` cannot use `std.process`, but it can call `util`,
   which does. Check direct names only, and say so in the docs.
2. **Re-exports.** An open file can have `pub const process = std.process;`. A
   restricted file then imports it. To stop this, the files of the project need
   rules too.
3. **Aliases.** `const s = std;` and then `s.process` must be found. So must
   `const Dir = std.Io.Dir;`.
4. **Values.** `const dir = util.open();` and then `dir.createFile(...)` names no
   forbidden thing. A syntax check cannot see it.
5. **Other forms.** `@field(std, "process")` and `extern fn` avoid the names.
   Report them in a restricted area, or accept them.
6. **Tests.** A test in the parser may need `std.testing` and temporary files.
   Leave out `test` blocks, as `debug_print` does.
7. **Silent rules.** A wrong path or a misspelled name matches nothing, and the
   check passes. An unknown path must be an error. Names are harder to verify.
8. **Upkeep.** With an allow list, each new use of `std` is an edit to
   `toolsx.zon`. If that happens often, people will turn the rule off. A deny
   list is quieter but lets new things through.

### Design B

1. **Module layout.** Modules cannot share a file, so a project with one module
   must be split first.
2. **Cycles of work.** Each new permission is a change to `build.zig`.
3. **`std` is open.** Each module can import all of `std`. So this cannot say
   "the parser does no I/O".

## What Zig already gives

In Zig 0.17.1, most I/O needs an `std.Io` value, and allocation needs an
`Allocator`. A function that gets neither as a parameter normally can do
neither. This is a permission system that the compiler checks.

It has gaps: `std.Io.Threaded.global_single_threaded` gives an `Io` to any code,
and `std.debug.print` writes without one. A short deny list for these names gives
much of the benefit for a small part of the work.

## Options

A size is S, M or L.

| Option               | What you get                                                   | Size |
| -------------------- | -------------------------------------------------------------- | ---- |
| Do nothing           | Pass `Io` and `Allocator` as parameters, and review            |      |
| Deny list            | Forbidden names for each path. No alias tracking past one file | S    |
| Full design A        | Allow lists, aliases, re-exports, `test` blocks                | M    |
| Design B as a helper | A function for `build.zig` that makes the restricted modules   | M    |

A deny list is the best first step. It tests whether you use such rules at all,
and allow lists can be added to the same setting later.

## Questions to decide

1. Which project needs a rule, and what is the rule?
2. Is it a guard against mistakes, or must it be impossible to get past?
3. Is an area a path, or a `build.zig` module?
4. Are the rules about `stdx` only, or also `std` and the files of the project?

## What was tested

In a scratch directory, with Zig 0.17.1:

- Design B: a permitted use compiled, and a forbidden one failed with
  `has no member named 'shell'`. It also built through a `build.zig`, and a type
  passed between a restricted module and an open one.
- A file cannot import a file of another module by its path. The compiler reports
  `file exists in modules` or `import of file outside module path`.

Design A was not tried. Its issues come from reading
[lint.zig](../src/lint/lint.zig).
