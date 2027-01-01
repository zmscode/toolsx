# The docs pages

The source of the pages of `toolsx docs`, in React and Tailwind. `main.wasm` of Zig
reads the `.zig` files, so the documentation comes only from them.

`toolsx` holds the built files, in `src/docs/app/`. A user needs no Bun.

## Work on the pages

```bash
bun install
bun dev
```

Then open the address that Vite shows. The two ports are in `ports.json`. `bun dev` starts `toolsx docs` in `../../stdx`,
when no docs server runs. For a different project, set `DOCS_PROJECT`. To use a
server that runs already, set `DOCS_SERVER=http://127.0.0.1:<port>`.

## Put a change in toolsx

```bash
bun run build
```

This writes `src/docs/app/`. Commit those files with the change, then build
`toolsx` again.

## Layout

| Path              | Contents                                                                    |
| ----------------- | --------------------------------------------------------------------------- |
| `src/pages/`      | One file for each view. `declaration/` is the page of a module or a type.   |
| `src/shell/`      | What stays on the screen: header, sidebar, search and "On this page".       |
| `src/term/`       | The terminal: its line, commands, prompt, history search and colours.       |
| `src/fonts/`      | The Nerd Font of the terminal, with only the characters that it needs.      |
| `src/components/` | Parts that the views use.                                                   |
| `src/lib/`        | Code with no view: the `main.wasm` wrapper, the model and the text helpers. |
| `src/styles/`     | The style sheet and the themes.                                             |
| `scripts/`        | `bun dev`, and the license file of the build.                               |
