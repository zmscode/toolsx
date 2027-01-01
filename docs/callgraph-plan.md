# Plan: `toolsx callgraph`

Status, 2027-01-01: the tool works. The fixes for correct answers are done. Speed,
polish and some hardening remain. The source is the "callgraph" section of
[ideas.md](ideas.md). The tests here used Zig 0.17.1 on macOS (aarch64).

How to use the tool is in [callgraph.md](../src/callgraph/callgraph.md). This
document gives the decisions, the facts behind them and the work that remains.

## Decisions

- Read the call graph from **AIR**, the typed form of the code in the Zig compiler.
  The compiler then resolves types, generics and methods, and LLVM is not used.
- AIR needs a Zig compiler that you build from source, with a small patch.
- Make the tool answer **questions**: who calls this, what is never used, what is
  recursive. A picture of the whole graph is too large to read.
- Identify only. A tool must not change code, so it reports candidates.
- No hot paths, loop analysis or dynamic graphs. A static graph does not know how
  often a call runs. Use a sampling profiler (`sample`, Instruments, `perf`).
  `lint` has `unbounded_loops` for loops.
- Settings are in `.tools.callgraph` of `toolsx.zon`, not in a `callgraph.zon`.
- Output for other programs is `--format=json` and `--format=dot`, not a log.

## Data sources

| Source                     | Resolves types and generics | Cost and risk                                                          |
| -------------------------- | --------------------------- | ---------------------------------------------------------------------- |
| AST (`std.zig.Ast`)        | No                          | Fast, works on code that does not compile. Many edges are guesses.     |
| ZIR (`std.zig.AstGen`)     | No                          | Same limit as the AST, and an internal format.                         |
| **AIR** (`--verbose-air`)  | Yes                         | Needs a patched compiler from source. Internal format.                 |
| LLVM IR (`-femit-llvm-ir`) | Yes                         | Works with the release compiler. Not chosen: LLVM gave trouble before. |
| ZLS as a library           | Partly                      | A large dependency that follows Zig versions.                          |

In `toolsx`, 1336 of 2763 calls have the form `x.name()` or `Type.name()`, where
`x` is not an import. In `stdx`, 4005 of 6950 have that form. The AST cannot say
which function most of these call. This is the reason to not use the AST.

## Similar projects

- [zig-mapper](https://github.com/zigtools/zig-mapper): uses ZLS and the AST, and
  writes DOT. Its README says not to use it. The last commit is from March 2023.
- [calligrapher](https://github.com/rand/calligrapher): written in Zig, but it
  reads only Python, with tree-sitter. Its `query` command is not implemented.

Neither one is a base for this tool. Cycle and reachability queries are the part
to write ourselves, and they are small.

## The compiler for AIR

`--verbose-air` does nothing in the Homebrew compiler. It works only in a compiler
that has debug extensions. A build from the 0.17.1 source, without LLVM, took
3 minutes and 3.7 GB of memory. The program is 23 MB.

```bash
zig build -Ddebug-extensions=true -Denable-llvm=false -Dversion-string=0.17.1 -Dno-lib --release=safe -j4 -p out
```

It uses the `lib` directory of the release compiler (`--zig-lib-dir`).

Without a patch, AIR is not enough. A call names its target by the short name only:
in the tests of `toolsx`, 628 calls read `init`. A function has no file or line.
A table of functions at container level does not appear at all.

[`src/callgraph/zig.patch`](../src/callgraph/zig.patch) corrects this:

- A function value has its module and full name: `std/debug.print`.
- Each function has `# Source: <module>:<file>:<line>`. The line starts at 0.
- Each container-level value has a `# Begin Value:` block.
- Large and deep values are not shortened.

## What AIR shows

A small test program gave these results in AIR:

| Zig code                   | In AIR                                            |
| -------------------------- | ------------------------------------------------- |
| method call `s.area()`     | `call` of `a.Shape.area`                          |
| generic `twice(u32, a)`    | `call` of `a.twice__func_854`                     |
| method of `List(u32)`      | A function `b.List(u32).get`                      |
| `even` and `odd`           | Calls in both directions, so the cycle is visible |
| `&even` as an argument     | The value `&a.even`, then a call of an operand    |
| `inline fn`                | `dbg_inline_block` with the name of the function  |
| `comptime ct(2)`           | Nothing                                           |
| function that nothing uses | Nothing                                           |

The test program of `toolsx` itself, before the buffer of the patch:

- 17 s to analyze and write AIR, 15 s of it system time.
- 38 MB and 723 361 lines, with 5339 functions and 1168 container-level values.

So the reader must read line by line and keep only names and edges.

## What the compiler and the build do

These cases work:

| Case                               | Result                                                                                                                                                      |
| ---------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `@call(.always_tail, f, ..)`       | `call_always_tail` of `f`                                                                                                                                   |
| `@call(.never_inline, f, ..)`      | `call_never_inline` of `f`                                                                                                                                  |
| `@call(.always_inline, f, ..)`     | `dbg_inline_block` of `f`                                                                                                                                   |
| `defer`, `errdefer`                | A call on each path that runs it                                                                                                                            |
| `anytype` function parameter       | The instance calls the given function                                                                                                                       |
| `std.mem.sort`, `{f}` format       | The instance in `std` calls the function of the project                                                                                                     |
| vtable at container level          | The `Value` block names each function                                                                                                                       |
| table of 150 functions             | Complete                                                                                                                                                    |
| function value set at run time     | The reference is in the code that stores it                                                                                                                 |
| `export fn`                        | It is a root                                                                                                                                                |
| C source in the project            | The build fails: this compiler cannot compile C. Without the `.c` files it works. A call from C into Zig is not visible, but its target is an `export` root |
| library, `build-lib`               | Only `export` functions and what they call                                                                                                                  |
| library, `test`                    | Also what the tests call. A `pub` function that no test calls is absent                                                                                     |
| target x86_64-linux, Windows, wasm | Works                                                                                                                                                       |
| `always_tail` on x86_64, Debug     | The build fails without `-fllvm`. With it, it works                                                                                                         |

Facts that shape the design:

- **One step is not enough.** The test program of `toolsx` has 2 functions of
  `mutate.zig`, and the program itself has 89. The graph joins the programs of
  `install` and of the test step.
- **A module name is not a directory.** Names come from `-M`, and in a test build
  `root` also has the test runner of Zig. The reader takes the directory of each
  module from the compile command. `join` needs module names that mean the same
  in each program.
- **Some named functions have no body.** In the tests of `toolsx`, 141 of 5150
  targets have none. Some are `inline` or type functions. Not all were checked.
- **AIR does not mark `export` functions or tests.** The roots are the functions
  that nothing else uses.
- **The compiler only compiles what something uses.** From those roots, no
  function of the project is out of reach. Dead code is thus what the source
  declares and the AIR does not have. This needs the AST, not reachability.
- **Each instance of a generic function calls its own functions.** One node for all
  of them joined `sortA` to the comparison of `sortB`. So `air.zig` and `join`
  keep instances apart. `graph.view` first makes one edge of each chain through
  hidden code, and then joins the instances with the same source.
- **A `pub` function of a library that no test calls is not in AIR.** The tool
  cannot see what it calls.
- `zig build --verbose` prints its commands also when all is cached.

## Design

- `callgraph.zig` takes the compile commands from `zig_build.zig`, which the
  release compiler gives. It runs each one again with the patched compiler, as
  Debug, with `-fno-emit-bin --verbose-air`. It removes C source files, and adds
  `-fllvm` for x86_64.
- `air.zig` reads the AIR of one program into nodes and edges. It is pure.
- `graph.zig` joins programs and answers the queries. It does not know where the
  edges come from, so a change of data source changes only `air.zig`.
- `unused.zig` compares the source, with the AST, and the graph.
- `report.zig` writes text, and `formats.zig` writes JSON and DOT.
- The AIR stays in memory. Each run compiles again.

Limits of `--unused`, from checks by hand. On `toolsx` the two lists had 0 and 37
functions, and on `stdx` 1 and 57.

- A function that only reflection reaches is "unused". The one such function of
  `stdx` is a test fixture for `bench.cases`.
- The tool knows no types. A function with the name of a used one goes to "not
  compiled", not to "unused".
- A file that no project build compiles, such as the test runner of
  `toolsx mutate`, is all "not compiled".
- `.allowed_cycles` hides a group that has one of its names. A function that is new
  in such a group is thus hidden too.

## Speed and memory

| Measure                            | `toolsx` before | `toolsx` now | `stdx` before | `stdx` now |
| ---------------------------------- | --------------- | ------------ | ------------- | ---------- |
| A run of `toolsx callgraph`        | 21 to 22 s      | about 2 s    | 39 to 41 s    | 7 to 9 s   |
| System CPU time of that run        | 20 s            | 0.4 s        | 48 s          | 2.3 s      |
| Programs that are compiled         | 2               | 2            | 12            | 12         |

"Before" is the compiler without the output buffer of the patch. Peak memory did
not change: up to 580 MB on `toolsx` and 1.8 GB on `stdx`, and it varies between
runs.

One program of `toolsx` (its tests) gives 52 MB of AIR. With the AIR written to a
file, its compile took 24 s before and takes 0.8 s now. Without `--verbose-air`
it takes 0.5 s.

## Correct answers: done

- A failed build step makes the answer say that it is incomplete, in text, JSON
  (`failed_steps`) and DOT. The exit code is then 1.
- `zig build callgraph-check -Dzig-air=<path>` compares the graph of
  `testdata/callgraph`, with one of each kind of call, with `expected.dot`. Run it
  for each new Zig version or patch.
- Errors go to standard error.
- Each function has the same name in each run.
- A configure error stops the tool after the first step.

## Remaining work

### Hardening

1. **Give the programs a time limit.** The patched compiler has none. Run it with
   `stdx.os.run`, which has a limit and takes a `stdx.mem.ByteSize`.
2. **Feed the reader bad text.** Add a fuzz test for `air.parse`: cut blocks, and
   strings that contain `(function '` or `# End`.
3. **Find the `--path` failure.** It exited with 1 and no output one time. Three
   more runs of the same question passed. Run it in a loop.
4. **Try Linux and x86_64.** The tool never ran there. For x86_64 it adds
   `-fllvm`, and the compiler has no LLVM, so test that first.

### Polish

1. **A script that builds the compiler.** It gets the Zig source, applies
   `zig.patch`, builds, and prints the path. Today each person does this by hand,
   so this is the largest gain here.
2. **Find the compiler without the flag.** Read an environment variable, such as
   `TOOLSX_ZIG_AIR`, after `--compiler` and before `toolsx.zon`. A path in a
   shared `toolsx.zon` is wrong on other computers.
3. **A clear first error.** When there is no compiler, say how to get one. The
   message now names this document.
4. **Names that are easy to type.** For a name that does not exist, show the names
   that are near it.
5. **A more useful summary.** Add the functions with the most callers.
6. **Explain "not compiled".** Group it: other target, comptime only, and no
   build. The tool cannot know all of these, so measure first how many it can.

### Speed and memory

Measure after each step.

1. **Compile programs at the same time.** They do not depend on each other. Limit
   the number by the processors and by the memory that a compile uses (about
   130 MB). _Done when:_ `stdx` takes less than half of its time now.
2. **Keep the graph of each program.** Write it to `.zig-cache/toolsx/callgraph`,
   with a key from the command, the source files and the compiler. A second run
   with no change then compiles nothing with the patched compiler.
   _Done when:_ a second run on `toolsx` takes less than 2 s.
3. **Use less memory.** The tool keeps all the AIR text of all programs in one
   arena. Use one arena for each program, and free the text after the graph is
   read. A reader that takes the text as a stream is the larger step. Do it only
   if the first is not enough. _Done when:_ `stdx` stays under 500 MB.

Step 2 needs a list of the source files of a program. Check what Zig gives for
this before you design the key. A key that misses a file gives old answers.

Show the phases of a long run with a progress line: build, compile, read and
report.

## Order

| Order | Work                     | Why                                |
| ----- | ------------------------ | ---------------------------------- |
| 1     | Polish, steps 1 to 3     | Another person can use the tool    |
| 2     | Speed, steps 1 to 3      | Worth it if the tool is still slow |
| 3     | The rest                 | As needed                          |

## Later, only if needed

Cycles in `toolsx check`, a TUI view and several targets in one graph.

## Open questions

- Is a compiler from source acceptable for each person who uses `callgraph`, and
  again for each Zig version?
- A larger patch can write only the edges, in a format that `toolsx` owns. The
  reader is then very small. The patch is harder to keep.
- Which functions of a library are roots? `pub` functions that no test calls are
  not in AIR, so the tool cannot see what they call.
- Is dead code the main goal? If it is, a `lint` rule for private functions that
  nothing in their file names is much smaller. It needs no compilation.
- Must it work on a project that does not compile, or follow calls into C code?
  This plan says no to both.

