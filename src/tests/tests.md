# tests

`toolsx tests` runs the tests of the project. It fails when a test fails, and when a
`test` block never runs.

## Why

Zig compiles a test only when the compiler analyzes the type or the file that holds
it. Zig gives no message for a test that it does not compile. Thus a test can look
good and never run. These tests do not run:

- a test in a file that nothing imports
- a test in a file that only unused code imports
- a test in a type that nothing uses, also a `pub` type
- a test in a generic type that no test makes

## Use

```bash
toolsx tests
```

It runs the `test` step of the project first. For a step with a different name, add
`--step=<name>`. Arguments after `--` go to `zig build`.

## When a test never runs

- For a file, import it in a `test {}` block: `_ = @import("tests/foo_test.zig");`.
- For a type, name it in a `test {}` block: `_ = Foo;`.
- Or delete the test.

To keep a test that does not run, put a comment with a reason on its line, or on
the line above:

```zig
// unrun-tests:allow: needs a Linux kernel
test "uses io_uring" {}
```

## How it works

1. The tool runs `zig build test --verbose`, which prints each compile command. It
   reads the commands of `zig test`.
2. For each command, it compiles the same modules with `runner.zig`, and without
   the flags that run tests. This runner writes the names of the tests and runs none.
3. The tool reads each `.zig` file of `.paths` and finds each `test` block.
4. A name such as `math.tests.math_test.test.adds` gives the file and the test. The
   names of the types before the test must match the types in the source.
5. The compiler names some types itself, such as a type from a labeled block. Then
   the file and the test name must match.

## Limits

- The tool knows only which tests the compiler puts in a program. A test that
  returns `error.SkipZigTest` counts as run.
- The tool checks the target and the options of your `test` step. A test that only
  a different platform compiles shows as never run.
- The tool runs its programs on this computer. A `test` step that builds for a
  different computer gives an error.
- The tool builds each test program one more time.
- Zig has no flag that compiles the tests and does not run them. Thus the `test`
  step runs first.
- A test program that your `test` step does not run is not checked. Its tests show
  as never run.
- The tool reads commands and names as Zig 0.17.1 writes them. A new Zig version can
  change them.
