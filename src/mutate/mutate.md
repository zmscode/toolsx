# mutate

Mutation testing for Zig. The tool changes the code in one small way, and runs the
tests. Each change is a **mutant**. A test that fails **catches** the mutant. A mutant
that no test catches **survives**, and it shows a weak or missing test.

```bash
toolsx mutate
```

This file tells you how to make mutation testing fast and safe, and gives the
measured numbers. The numbers are from Zig 0.17.1 on an Apple silicon Mac with 12
CPU cores and 16 GB of memory.

## How it works

```mermaid
flowchart TD
    A["Copy the project"] --> B["Find the mutants in each file"]
    B --> C["Write all mutants into the copy"]
    C --> D["Build one test program"]
    D -->|"a mutant does not compile"| E["Exclude it"]
    E --> D
    E --> K["Build it alone"]
    D --> F["Run each test alone. Record what it reaches"]
    F --> G{"Can a test catch the mutant?"}
    G -->|"no test reaches it"| N["Not reached"]
    G -->|"no test gets a different value"| I["Survived"]
    G -->|"yes"| J["Fork a process. Run those tests, quickest first"]
    J -->|"a test fails, crashes or hangs"| H["Caught"]
    J -->|"all tests pass"| I
    K --> H
    K --> I
```

## Rules that make it fast

1. **Build all mutants into one program.** A variable selects the mutant when the
   program runs. In most tools, one build for each mutant is the largest cost.
2. **Change the code at the place of the mutant.** Do not copy functions. Each
   operand runs once, and each line keeps its number.
3. **Keep the code of each mutant small.** At each mutant, the program calls one
   function that records it.
4. **Build without debug information, and without checks that safe Zig code does
   not need.** A mutant prints no trace, and the build compiles no C code.
5. **Run only the tests that reach the mutant.** The changed code records this, so
   you do not need a coverage tool.
6. **Do not run a test that cannot catch the mutant.** `<` and `<=` give the same
   value unless both sides are equal. The tool records when the values differ, for
   boundary and arithmetic mutants.
7. **Stop at the first failing test.** Run the test that caught the mutant last time
   first. Then run the quickest tests first.
8. **Fork a process for each mutant.** The program does not load again.
9. **Fork from several processes.** One process starts its children one at a time.
   On a computer with many CPUs, this limits the speed.
10. **Give each test its own time limit.** The CPU limit is 100 ms plus 5 times the
    CPU time of the test with no mutant. A limit on CPU time does not fail because
    other programs run.
11. **Make a crash cheap.** A panic ends the process at once, without a stack trace.
12. **Start the longest jobs first.** No long job then starts near the end.
13. **Build single mutants while the other mutants run.** The tool does this only
    when the tests can keep all their processes and memory.

### One build for all mutants

The tool changes a copy of each file. This line:

```zig
if (a < b) return;
```

becomes this line, with a helper at the end of the file:

```zig
if (mutate__m7(a, b)) return;
inline fn mutate__m7(a: anytype, b: anytype) @TypeOf(a < b) { return if (mutate__at(7, mutate__equal(a, b))) a <= b else a < b; }
```

The real helper uses longer parameter names, so that no name in the file can shadow
them. `mutate__at(7, ...)` is true only when mutant 7 is active. It also records that
the code reached mutant 7, and whether `<` and `<=` gave different values. Line
numbers do not change, so a compile error points to its mutant. The tool excludes
that mutant and builds again. It builds that mutant alone.

The tool changes only code in function bodies. Types, `comptime` blocks, test blocks
and test files do not change. Top-level constants also do not change. The tool does
not mutate a write of `undefined`, because no correct test can see a change there.

## Rules that keep the computer safe

A mutant can make a program use all the memory, or loop without end. These rules
limit the damage.

1. **Limit the memory of every program.** The tool reads the memory footprint of the
   compiler and of each test process. The footprint includes compressed and swapped
   memory, which the resident size does not include. By default, all programs together
   get half of the memory of the computer.
2. **Limit the time of every compiler run.** A compiler can hang and use no more
   memory. A build of the whole project, and the `zig build` step that gives the
   modules, get 600 s each. No earlier step gives a time to scale from. The step
   runs your tests too. Set a higher `--build-timeout` for a very slow project. The
   build of a single mutant gets 60 s plus ten times the shared build.
3. **Run fewer processes when they need more memory.**
4. **Stop the whole process group of a test.** A test can start other programs.
5. **Delete files only in a directory that the tool made.** The work directory must be
   empty the first time.
6. **Do not copy a work directory with the project.** A copy that holds itself has no
   end.

**Do not use `-fno-llvm` or `-fincremental` here.** With Zig 0.17.1 on Apple silicon,
`-fno-llvm` made the compiler use more than 2 GB in 4 s on `stdx`. Without a limit,
it used 17 GB and the Mac crashed. `-fincremental` failed with a panic. The tool
passes neither option.

## Measured results

The first code base is `stdx`. The second is 5,550 lines of layout code with many
floating-point numbers, from a different project.

| Time for all mutants                     | `stdx`      | Second code base |
| ---------------------------------------- | ----------- | ---------------- |
| Tests                                    | 42          | 53               |
| Mutants                                  | 432         | 1,622            |
| One build for each mutant, one at a time | about 890 s | not measured     |
| One build for each mutant, 6 at a time   | 94 to 115 s | 237 to 290 s     |
| This tool                                | 1.4 s       | 2.7 s            |

The 890 s measurement used an earlier set of 436 mutants.

To show what a rule gains, turn it off:

| Change                                        | `stdx` | Second code base |
| --------------------------------------------- | ------ | ---------------- |
| None                                          | 1.4 s  | 2.7 s            |
| `--jobs=1`: one process at a time             | 2.7 s  | 13.8 s           |
| `--all-tests`: every test for every mutant    | 1.6 s  | 16.1 s           |
| `--order=file`: tests in file order           | 1.4 s  | 3.8 s            |
| `--exec`: a new program start for each mutant | 1.4 s  | 3.0 s            |

No option turns these off, so they show the time before and after each change:

| Change                                   | Time             | Measured on                             |
| ---------------------------------------- | ---------------- | --------------------------------------- |
| Fork from several processes              | 7.0 s to 2.5 s   | Run phase with 48,000 mutants           |
| One function records each mutant         | 2.7 s to 2.0 s   | Build with 48,000 mutants               |
| Build without debug information          | 2.0 s to 0.8 s   | Build of `stdx`                         |
| Build without checks that are not needed | 0.82 s to 0.71 s | Build of `stdx`                         |
| Skip tests that cannot change a value    | 2.6 s to 1.7 s   | Run phase of the second code base       |
| Build single mutants during the run      | 2.6 s to 2.0 s   | Run and single builds, second code base |
| One time limit for each test             | 2.0 s to 0.15 s  | One hanging mutant with 20 tests        |

Time of each phase:

| Phase                | `stdx`       | Second code base                    |
| -------------------- | ------------ | ----------------------------------- |
| Build                | 0.7 s        | 0.45 s                              |
| Run each test alone  | 0.1 to 0.3 s | 0.2 to 0.5 s                        |
| Run the mutants      | 0.6 s        | 2.0 s                               |
| Build single mutants | none         | 1.2 s for 2 mutants, during the run |

On macOS, the first start of a new program costs about 0.2 s.

On the second code base, the mutants that survive use about 90% of the CPU time of
the run phase. Each of them runs all of its tests. A faster slow test helps more than
a change to the tool.

A run does not fill the disk. The work folder holds one copy of the project and one
test program, and the next run replaces them. For `stdx`, the folder is 3 MB. Each
run adds about 4 KB to the global cache of Zig.

## Checked results

The `--alone` mode builds one program for each mutant, with the mutant written into
the source. This method is slow and simple, so it can check the fast method. "Same
result" means caught or not caught. A mutant that the fast method shows as "not
reached" survives alone, or does not compile alone.

- On `stdx`, both methods give the same result for all 432 mutants.
- On the second code base, they give the same result for 1,619 of 1,622 mutants.
- The 3 others are in a function that a `comptime` block also calls. Alone, these
  mutants do not compile. In the one program, code that runs at compile time does not
  change, so a test catches them.

The results on `stdx`: the tests catch 341 of the 403 mutants that they reach (84.6%),
and no test reaches 29 mutants.

## Config file

`toolsx mutate` reads `.tools.mutate` of `toolsx.zon` in the project directory, and
`.project`. `toolsx init` makes the file.

| Setting                             | Flag             |
| ----------------------------------- | ---------------- |
| `.source_paths_to_mutate`           | `--src`          |
| `.work_directory_path`              | `--work`         |
| `.only_lines_changed_since_git_ref` | `--since`        |
| `.one_mutant_per_line_max`              | `--one-per-line` |
| `.parallel_process_count`           | `--jobs`         |
| `.parallel_build_count`             | `--builds`       |
| `.memory_megabytes_max`             | `--memory`       |
| `.build_timeout_seconds`            | `--build-timeout` |
| `.build_optimize_mode`              | `--optimize`     |
| `.caught_mutants_percent_min`       | none             |

With `.caught_mutants_percent_min`, the run fails when tests catch a lower percent of
the mutants that they reach. It also fails when they reach none of them.

In an override of `check`, 0 gives a number back to the tool, and `""` mutates each
line.

A flag overrides the file, and the file overrides the default. A misspelled setting
is an error. To use a different file, add `--config=<path>`. It has the same form as
`toolsx.zon`, and the path is relative to the project directory.

## The project

- The default root file is `src/root.zig`, `src/<name>.zig` or `src/main.zig`, where
  `<name>` is the name in `build.zig.zon`.
- The tool mutates the `.zig` files of your `.paths`, or of each `--src`.
- It takes the modules that the root imports from the test program of your test
  step. Or give each with `--module=name=path`.
- A module that the root imports cannot import a different module.

## Fuzz tests

In an ordinary test run, a `std.testing.fuzz` test gets its corpus and an empty
input. Under `mutate`, it also gets 100 random inputs from `inputs.zig`. The
inputs are the same on each run.

A `std.testing.Smith` cannot use random bytes directly: each slice is then empty.
Each input has the form that the `Smith` reads for a slice. A test that reads
other values gets the lowest permitted value most of the time.

| Inputs | Caught, fuzz tests only | Caught, all tests |
| ------ | ----------------------- | ----------------- |
| 0      | 8                       | 912               |
| 100    | 66                      | 912               |
| 1000   | 67                      | 912               |

We measured 1,171 mutants in `stdx`. The other tests already catch each mutant that
the random inputs catch. Thus the inputs help a project that has few other tests.
The time of a run did not change much.

A test must not depend on the number of inputs that a fuzz test gets.

## Large projects

The time grows with the number of mutants and the number of tests. Use these options:

| Option               | Effect                                                                  |
| -------------------- | ----------------------------------------------------------------------- |
| `--since=<ref>`      | Only mutants on lines that changed since the git ref, committed or not. |
| `--one-per-line`     | At most one mutant for each line.                                       |
| `--only=<path:line>` | Only the mutants of one line. Use it while you write a test.            |
| `--list`             | List the mutants and stop.                                              |
| `--jobs=<n>`         | Parallel processes. The default is the CPU count.                       |
| `--builds=<n>`       | Parallel builds of single mutants. The default is half of `--jobs`.     |
| `--memory=<MB>`      | Memory for all programs together. The default is half of the memory.    |
| `--build-timeout=<s>` | Time for each build of the whole project. The default is 600 s.        |
| `--optimize=safe`    | Faster tests and a slower build.                                        |

`--since` and `--only` put only the selected mutants into the build. The build
still compiles the whole project, so they shorten the run phase more than the build.

A generated project with 48,000 mutants and 4,001 tests takes 5.1 to 5.5 s. The
build takes 2.1 s, and the mutants take 2.5 s.

On the second code base, `--optimize=safe` cut the run phase from 2.0 s to 0.5 s. It
also raised the build from 0.45 s to 2.9 s. Use it when the run phase is much longer
than the build. A verdict can differ between the modes, because code can test
`builtin.mode`.

Google mutates changed lines, and at most one mutant for each line. See [Practical
Mutation Testing at Scale](https://arxiv.org/abs/2102.11378). In CI, run
`--since=origin/main` on each pull request. Run all mutants at night.

## Use it

```bash
toolsx mutate
```

```bash
toolsx mutate --since=HEAD
```

The work files are in `.zig-cache/mutate`. `results.tsv` has one line for each
mutant. Put `// mutate:skip` on a line to exclude its mutants.

| File         | Job                                                     |
| ------------ | ------------------------------------------------------- |
| `mutate.zig` | Copies the project, builds, runs and reports.           |
| `sites.zig`  | Finds the mutants and writes the changed copy.          |
| `runner.zig` | The test runner that forks one process for each mutant. |
| `config.zig` | The settings of `.tools.mutate`.                        |
| `select.zig` | `--since`, `--one-per-line` and the last catching test. |
| `inputs.zig` | Makes the random inputs for fuzz tests.                 |
| `memory.zig` | Reads the memory footprint of a process.                |

## Limits

- The runner uses `fork`, so it runs on macOS and Linux only.
- It builds with `zig test`. It takes the modules from your `test` step, but not
  other settings, such as C libraries and compiler flags.
- A test that needs an earlier test fails when it runs alone. The tool then stops.
- Tests that write to the same file path can disturb each other. If they fail with no
  mutant, the tool runs one test at a time. If the tool does not see it, use
  `--jobs=1`.
- A mutant in code that only the compiler runs shows as "not reached".
- Code in `tests` and `test` directories, `*_test.zig`, `*_tests.zig` and `build.zig`
  gets no mutants. A `tests` directory that holds `tests.zig` is a module, so only
  its `*_test.zig` files get none.
- The tool copies the project without caches and without symbolic links. Large asset
  files make the copy slow.
- It has no CI sharding.

## External tools that can help

| Tool                                              | Use it to                                | Note                                                   |
| ------------------------------------------------- | ---------------------------------------- | ------------------------------------------------------ |
| [samply](https://github.com/mstange/samply)       | Find where a slow test spends its time.  | Records a program on macOS and Linux.                  |
| Instruments                                       | Do the same, with Apple tools.           | Comes with Xcode, as `xctrace`.                        |
| [hyperfine](https://github.com/sharkdp/hyperfine) | Compare the time of two commands.        | Runs each command many times.                          |
| `zig build --time-report`                         | Show where the compiler spends its time. | Part of Zig 0.17.1.                                    |
| [poop](https://github.com/andrewrk/poop)          | Compare two commands with CPU counters.  | Linux only.                                            |
| [Mull](https://github.com/mull-project/mull)      | Mutate LLVM bitcode.                     | Not tested with Zig. It needs a matching LLVM version. |

A coverage tool such as kcov is not necessary, because the tool records what each test
reaches.

To find the slowest tests, read `baseline.txt` after a run:

```bash
awk -F'\t' '{split($1, f, " "); print f[3], $2}' .zig-cache/mutate/baseline.txt | sort -nr | head
```

The first column is the CPU time in microseconds. Then run `samply record
.zig-cache/mutate/test_bin`, which runs all tests with no mutant.

## Sources

- [Practical Mutation Testing at Scale: A view from Google](https://arxiv.org/abs/2102.11378)
- Other mutation tools: [zentinel](https://github.com/oly-wan-kenobi/zentinel),
  [zigmut](https://github.com/q-uint/zigmut),
  [StrykerJS](https://github.com/stryker-mutator/stryker-js),
  [PIT](https://github.com/hcoles/pitest),
  [cargo-mutants](https://github.com/sourcefrog/cargo-mutants),
  [Mull](https://github.com/mull-project/mull)
