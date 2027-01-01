# Plan: `toolsx callgraph`

Status, 2027-01-01: the tool works. The fixes for correct answers are done. Speed,
some polish and hardening remain. The ideas are in [ideas.md](ideas.md). The tests
here used Zig 0.17.1 on macOS (aarch64).

How to use the tool is in [callgraph.md](../src/callgraph/callgraph.md). This
document gives the decisions, the facts behind them and the work that remains.

## Goal

Code that an AI writes needs tools that are thorough and hard to break, so that the
code is correct and stays correct for years. For `callgraph` this means: both
questions matter, who calls this and what is never used. An answer that can be
incomplete must say so. The tool must keep working with new versions of Zig.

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

From their source code on 2027-01-01, unless the table says other. Nothing was run.

| Project | What it does | What to copy |
| --- | --- | --- |
| Go [`callgraph`](https://pkg.go.dev/golang.org/x/tools/go/callgraph) (`rta`, `vta`) | A call through a value goes to each function whose address is used and whose type is the same. `vta` also follows values through fields | Both, for calls through a value |
| Go [`deadcode`](https://pkg.go.dev/golang.org/x/tools/cmd/deadcode) | Declared functions minus those reachable from the roots. `-whylive` shows a chain from a root | `--why`, and reachability for `--unused` |
| [cargo-call-stack](https://github.com/japaric/cargo-call-stack) | One fake node for each function type. Unknown targets are a `?` node. It needs one fixed nightly, and its last push is from 2024 | The `?` node. Do not depend on one compiler version with no check |
| LLVM `CallGraph` | Explicit nodes for callers and callees outside the module | The same |
| [zwanzig](https://github.com/forketyfork/zwanzig) | AST only. An unknown receiver counts as a use of each such name. Public API files are exempt | Exempt public API, and comments that suppress a finding |
| [fallow](https://github.com/fallow-rs/fallow), [knip](https://knip.dev/) (docs only) | A baseline file of known findings. A stale entry fails. fallow exits with 2, not 0, when it cannot judge | A baseline by name, not by line, for `check` |
| [Kani](https://github.com/model-checking/kani) | `setup` downloads a prebuilt bundle for the platform | Prebuilt compilers |
| [dylint](https://github.com/trailofbits/dylint) | Builds its driver one time for each toolchain and keeps it in the home directory | The same, for `--setup` |
| [zig-mapper](https://github.com/zigtools/zig-mapper), [calligrapher](https://github.com/rand/calligrapher), ZLS | The AST, tree-sitter or ZLS. Not complete, or for a different language | Nothing for the calls. zig-mapper groups its DOT output by container |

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

### Compiler setup

Each person must now build a compiler, and again for each Zig version.

1. **`toolsx callgraph --setup`.** Put `zig.patch` and the build steps in the
   binary. Keep the compiler in `~/.cache/toolsx/zig-air/<zig version>`, and find
   it there with no setting. Run the checks of `callgraph-check` after the build.
   _Done when:_ one command on a new computer makes `toolsx callgraph` work.
2. **Prebuilt compilers.** CI builds one for each Zig version and platform, and
   puts it in a GitHub release. `--setup` downloads it, checks a SHA-256 that is
   in `toolsx`, and builds from source only when there is none.
3. **A job for new Zig versions.** It applies `zig.patch` to each new Zig and runs
   `callgraph-check`.

### Calls through a value

AIR already has types. A call through a value reads an instruction with a function
pointer type, and a field read shows the type and the field. A function that is
only referenced has no type in the text.

1. **Write the type of each function.** Add a `# Type:` line to `zig.patch`, next
   to `# Source:`.
2. **Link each such call to its candidates:** the functions whose address is used
   and whose type is the same. Give these edges the kind `may call`.
3. **Use the field.** For a call through a field of a struct, keep only the values
   of that field. A value that the reader cannot follow stays unknown.
4. **Show what is unknown.** `--callers`, `--path` and `--cycles` say when a call
   with no known target can change the answer.
5. **`--why=<name>`.** The shortest chain from a root to the function.

Zig has no type information before AIR: ZIR is made before type analysis.
The patch could also write `Zcu.reference_table`, which has each reference between
declarations. It does not say if a reference is a call.

### The next Zig version

The master branch of Zig has no `--verbose-air` (seen 2027-01-01). AIR is printed
with `--debug-log`, which needs a compiler that is built with `-Dlog`. Change the
patch, the build steps and the reader for that version.

### Hardening

Done: each compile with the patched compiler stops after 600 s, and tests give
`air.parse` cut, changed and random text. The `--path` failure did not come back
in 200 runs on `testdata/callgraph` and 84 runs on `toolsx`, so its cause stays
unknown.

1. **Try Linux and x86_64.** The tool never ran there. For x86_64 it adds
   `-fllvm`, and the compiler has no LLVM, so test that first.

### Polish

Done: `build-compiler.sh` builds the compiler, `TOOLSX_ZIG_AIR` gives its path,
and the message without a compiler says both. An unknown name gives the near
names, and the summary lists the functions with the most callers.

1. **Explain "not compiled".** Group it: other target, comptime only, and no
   build. The tool cannot know all of these, so measure first how many it can.
2. **Progress for each phase.** The progress line now shows only `zig build <step>`.
   Also show the compile, read and report phases, with the count of programs.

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

## Order

| Order | Work                          | Why                                     |
| ----- | ----------------------------- | --------------------------------------- |
| 1     | Compiler setup, step 1        | Without it, few people use the tool     |
| 2     | Calls through a value         | An answer must not miss callers         |
| 3     | Compiler setup, steps 2 and 3 | The tool keeps working with new Zig     |
| 4     | The rest                      | As needed                               |

## Later, only if needed

Cycles in `toolsx check`, a TUI view and several targets in one graph.

## Open questions

- A larger patch can write only the edges, in a format that `toolsx` owns. The
  reader is then very small. The patch is harder to keep.
- Which functions of a library are roots? `pub` functions that no test calls are
  not in AIR, so the tool cannot see what they call.
- Must it work on a project that does not compile, or follow calls into C code?
  This plan says no to both.

