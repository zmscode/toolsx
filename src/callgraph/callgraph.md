# callgraph

Shows who calls what in a project, which functions are recursive, and which
functions no build compiles.

```bash
toolsx callgraph
toolsx callgraph --callers=sites.addBinary --depth=3
toolsx callgraph --path=main.main,sites.addBinary
toolsx callgraph --unused
toolsx callgraph --format=dot --callees=main.main --depth=3 > calls.dot
```

## The compiler

The release compiler of Zig cannot write the calls. `callgraph` needs a Zig
compiler with [zig.patch](zig.patch), which has the same version as your `zig`.
The patch makes `--verbose-air` write the analysed code of each function. Build
that compiler one time:

```bash
toolsx callgraph --setup
```

It downloads the source of Zig, applies the patch and builds. It takes some
minutes and about 4 GB of memory. It then checks that `callgraph` gives the
right graph of a small project, and keeps the compiler only when it does. The
compiler is in `~/.cache/toolsx/zig-air`, or below `XDG_CACHE_HOME`. A new Zig
version or a new patch needs `--setup` again.

To build without `toolsx`, run [build-compiler.sh](build-compiler.sh).

`callgraph` takes the compiler from the first of these:

1. `--compiler=<path>`.
2. The environment variable `TOOLSX_ZIG_AIR`.
3. `.tools.callgraph.compiler_path` in `toolsx.zon`. A path there cannot start
   with `~`. It is often wrong on a different computer.
4. The compiler that `--setup` built.

To check a compiler that you built by hand, run this in the `toolsx` source:

```bash
zig build callgraph-check -Dzig-air=<full path of the compiler>
```

## Questions

Give at most one.

| Option                | What it shows                                      |
| --------------------- | -------------------------------------------------- |
| (none)                | The counts, and the functions with the most callers |
| `--callers=<name>`    | The functions that call this one                   |
| `--callees=<name>`    | The functions that this one calls                  |
| `--path=<from>,<to>`  | The shortest chain from one function to the other  |
| `--cycles`            | Each group of recursive functions                  |
| `--unused`            | The functions that no build compiles               |

A name is the whole name of a function, or its last parts, such as
`Parser.hex`. When more than one function ends with it, the tool lists them.
For a name that no function has, it lists near names.

| Option          | What it does                                                   |
| --------------- | -------------------------------------------------------------- |
| `--depth=<n>`   | How far `--callers` and `--callees` go. The default is 1       |
| `--external`    | Also shows std and the dependencies                            |
| `--format=<f>`  | `text` (the default), `json` or `dot`                          |
| `--step=<name>` | Reads one build step, not `install` and the test step          |

Arguments after `--` go to `zig build`.

When a build step fails, the answer says that it can be incomplete, and the exit
code is 1. A `build.zig` that refuses to run stops the tool.

## The graph

- A function is one node. All instances of a generic function are one node.
- A chain through `std` is one edge, so a callback that `std` calls is there.
- A **call** is a direct call. **inline** is an `inline` function. **reference**
  means that the address of a function is used, but it is not called there.
- **may call** is a call through a pointer or a vtable. Its targets are the
  functions of the same type whose address is used in the same program. Error
  sets do not count in that type. A call with no such function has no known
  target, and the summary counts it.
- The graph is of a Debug build for the target of the computer.

## Calls through a value

The type alone selects the targets, so `may call` lists more functions than a run
can reach. Two cases give many:

- A writer, allocator or other vtable type: each call through it may call each
  implementation.
- `Io.async` and `Io.concurrent`: all tasks start through one type.

`--callers`, `--callees` and `--path` show these edges with "may call". `--path`
takes certain calls first. `--cycles` does not count them. The summary counts
them apart.

## Unused functions

- **unused**: no build compiles it, and no other code names it.
- **not compiled**: no build compiles it, but code names it. It can be code for a
  different target, code that runs at comptime, or code that no build reaches.

Check each one before you remove it. The tool knows no types, so a function with
the name of a used one is "not compiled", not "unused". A function that only
reflection reaches, such as with `@typeInfo`, is "unused".

## JSON and DOT

The answer goes to standard output. The output of a build shows only when the
build fails, and it then comes before the answer.

JSON has `functions` (`name`, `path`, `line`, `kind`) and `edges` (`from`, `to`, `kind`).
`from` and `to` are positions in `functions`. `--cycles` and the summary add
`groups`, each a list of positions. The summary adds `calls_through_a_value`.
`--unused` has `unused`, `not_compiled` and `steps`. All have `failed_steps`, the
build steps that failed.

A `kind` of `value` is a constant with functions in it, such as a table. Thus
`functions` can be longer than the count in the summary.

In DOT, a `value` is an ellipse, an `inline` edge is dashed, a `reference` edge is
dotted and a `may_call` edge has an empty arrowhead. `--unused` has no DOT form. To make a picture with Graphviz:

```bash
dot -Tsvg calls.dot -o calls.svg
```

## Config file

```zig
.tools = .{
    .callgraph = .{
        .compiler_path = "/path/to/zig-with-patch",
        // Functions that `--unused` must not list.
        .extra_roots = .{"src/root.zig:init"},
        // One function of each group that is recursive on purpose.
        .allowed_cycles = .{"Renderer.render"},
    },
},
```

`excluded_paths` of `.project` also applies.

## Limits

- The project must compile.
- Calls into C code are not followed.
- Each run builds the project and then compiles each program again. Nothing is
  kept from the last run. On `toolsx` a run takes about 2 s.
