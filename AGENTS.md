# Notes for agents

## Version control

This repository uses [jj](https://github.com/jj-vcs/jj), with a git repository
beside it. Use `jj` commands for status, diffs and commits.

- Commit only the files of your task: `jj commit <paths> -m "<message>"`.
  Other work can be in the same working copy.
- Commit only when the user tells you to.
- `jj commit` does not move the `main` bookmark. To move it, use
  `jj bookmark set main -r @-`.

## Code

`toolsx` depends on [stdx](../stdx) by path. `stdx` must not depend on `toolsx`,
because Zig gives an error when two local packages depend on each other.

Obey the [style guide of stdx](../stdx/docs/style.md). Before you commit, run:

```bash
zig build test && zig build run -- check
```

## Memory

Do not pass `-fno-llvm` or `-fincremental` to Zig. With Zig 0.17.1 on macOS, these
flags can use all the memory of the computer or stop the compiler.
