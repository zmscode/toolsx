# Faster mutation tests: findings and plan

Date: 2027-01-01. Status: a proposal. No source file changed.

## Result

`toolsx mutate` already uses the fastest of the three methods that we compared. It
puts all mutants into one test program (mutant schemata), with a fallback to one
build for each mutant that the program cannot hold. This is a hybrid.

Do not replace it with a `std.Build` graph. Make its slow parts faster.

## What exists

| Request                   | State in `toolsx mutate`                                         |
| ------------------------- | ---------------------------------------------------------------- |
| Mutants from the AST      | Done (`sites.zig`). The tool makes all mutants before the build. |
| Manifest                  | Partial. `--list` prints the mutants. `results.tsv` comes after. |
| Mutant schemata           | Done. A variable selects the mutant at run time.                 |
| Coverage-guided tests     | Done. Each test records the mutants that it reaches.             |
| Early termination         | Done. The first failed test stops the mutant.                    |
| Bounded parallel work     | Done. `--jobs`, `--builds`, `--memory` and time limits.          |
| Cache                     | Partial. It keeps only the last test that caught each mutant.    |
| Resume after an interrupt | Missing.                                                         |
| `std.Build` graph         | Missing. The tool runs `zig test` directly.                      |
| Incremental compilation   | Not used. See below.                                             |

## Measurements

Zig 0.17.1, Apple M6, 12 CPU cores, 16 GB, macOS. The project is a copy of `stdx`
(commit `d5535eb`) with 659 tests and 6279 mutants. We used two sets of source
files that do not write files or start programs:

- set A: `src/csv` and `src/sort`, 147 mutants
- set B: `src/math`, 642 mutants

### One program for all mutants, and one build for each mutant

| Method                                | Set | Time   | Time for each mutant |
| ------------------------------------- | --- | ------ | -------------------- |
| One program (default), repeat run     | A   | 17.6 s | 0.12 s               |
| One program, new work directory       | A   | 19.3 s | 0.13 s               |
| One build for each mutant (`--alone`) | A   | 109 s  | 0.74 s               |
| One program (default)                 | B   | 16.1 s | 0.025 s              |

The first run of set A took 35.1 s. We did not examine the cause.

For set A, the default method and `--alone` agree on caught or not caught. We
compared 145 mutant keys and found no difference. We did not run `--alone` on set B.

### Time of each phase, in seconds

| Phase                        | Set A, 147 mutants | Set B, 642 mutants |
| ---------------------------- | ------------------ | ------------------ |
| Build, with repair builds    | 3.0 (2 builds)     | 3.7 (3 builds)     |
| Run each test with no mutant | 2.2                | 2.4                |
| Run the mutants              | 0.13               | 0.20               |
| Build single mutants         | 11.9 (11 mutants)  | 9.6 (8 mutants)    |

The single builds take 60% to 68% of the time. The run phase takes about 1%.

### A `std.Build` graph

We made 48 copies of `stdx`, each with a different source line. Each copy got one
`addTest` step and one run step, which runs all tests. The cache was new.

| Method                        | Time   |
| ----------------------------- | ------ |
| `zig build -j6 --maxrss 8G`   | 81.3 s |
| `zig build -j12 --maxrss 8G`  | 57.2 s |
| `xargs -P6` with `zig test`   | 75.9 s |
| Second `zig build`, no change | 5.3 s  |

- The graph is not faster than `xargs` in a clear way. The compiler does the work.
- At 1.2 s for each mutant, all 6279 mutants can take about 2 hours. This is an
  estimate from 48 mutants.
- The second run shows that the Zig cache can keep successful steps.
- A caught mutant is a failed step. A tool must read the build output to get the
  results.
- `max_rss` is a value that a step declares. We found no proof that `zig build`
  stops a step that uses more.
- The graph runs all tests of each mutant. It has no test selection.

One compile of the `stdx` test program took 2.5 s. After a change of one line, the
next compile took 2.6 s. The cache does not reuse parts of a compile.

### Incremental compilation

We did not measure it. `AGENTS.md` forbids `-fincremental` on macOS, because it can
use all the memory. [mutate.md](../src/mutate/mutate.md) records a panic with Zig
0.17.1. The Linux result is not known.

Schemata remove most of the need for it. Incremental compilation can help only the
repair builds and the single builds.

## Problems found

1. **The tool cannot run on the current `stdx`.** Two tests in
   `heap/tests/stats_test.zig` need source lines. The tool builds with `-fstrip`, so
   these tests fail with no mutant, and the tool stops. We skipped both tests in our
   copy.
2. **One unstable test can make a run very slow.** With `--builds 12`, a test failed
   when tests ran together. The tool then used one job and one build. Set A took
   503 s. This run says nothing about the best number of builds.
3. **One compile error can move many mutants to single builds.** In set A, errors
   in `std.Io.Writer` moved 11 mutants out of the one program. Only 1 of the 11 is
   invalid alone. A possible cause is a changed condition that `comptime` code needs.
   We did not prove this.
4. **Unstable test in `stdx`.** `a signal to the caller stops the program` in
   `os/tests/process_test.zig` crashed in the `std.Build` measurement.

## Plan

Do the steps in this order. After each step, the verdicts must agree with
`--alone` on set A and set B.

1. **Build with debug information when the baseline fails.** Try again without
   `-fstrip` before the tool stops. A `stdx` build then costs more time. An older
   measurement gave 2.0 s in place of 0.8 s.
2. **Isolate unstable tests.** Run only the failed tests one at a time. Do not
   lower the number of builds.
3. **Move fewer mutants to single builds.** When an error has no mutant on its
   line, first exclude only the condition mutants of the function. Then build
   again. Exclude the other mutants only if the error stays. If no mutant of set A
   needs a single build, set A can go from 17.6 s to about 6 s. One more repair
   build adds time to this number.
4. **Cache results and resume.** Write each verdict as soon as the tool has it. The key is a
   hash of all input files, the Zig version, the options and the runner. Also keep
   the list of excluded mutants and the baseline. A change to one file then removes
   all entries. A smaller key is not safe, because `comptime` code can connect any
   two files. Unstable and time-limit results need care before the tool keeps them.
5. **Write a manifest before the build.** Write ID, path, line, kind and change to
   `mutants.tsv`.
6. **Optional: add a `zig build mutate` step.** It runs `toolsx mutate`. It does not
   make one step for each mutant.
7. **Optional: measure `-fincremental` on Linux,** with a memory limit. Use it only
   if it makes the repair builds and single builds clearly faster.

## Limits of these measurements

- Most numbers come from one run. Small differences are not reliable.
- We did not run all 6279 mutants. Some of them change code that writes files or
  starts programs.
- We measured one project on one computer.
