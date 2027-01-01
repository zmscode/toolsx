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

## The reader

The terminal is the way in, and the reader is for reading. Obey these rules when
you change it.

1. The page does not move. A name that you open shows beside it.
2. The panel does one thing at a time: files, headings, saved names or one name.
3. Prose has a proportional type, with about 70 characters in a line. Names and
   code have the type of the terminal. The terminal's grid cannot do this, so
   the reader is not drawn in the terminal.
4. A heading is larger than its text, and has more space above it than below it.
5. A list of names has two columns: the name, then what it is.
6. Each key is also a button.

The rules come from the `frontend-design` skill of Anthropic, the layout and type
notes of [impeccable](https://github.com/pbakaus/impeccable) and
[Nielsen Norman Group on how people scan](https://www.nngroup.com/articles/layer-cake-pattern-scanning/).

## Motion

The motion gives the feel of a computer. Obey these rules when you change it.

1. Each animation shows a change, such as a new page or a key that you pressed.
   Nothing moves behind the window.
2. A person does not wait for it. It is shorter than half a second, and the keys
   work while it runs. The boot log takes longer, so a key ends it.
3. It shows true things only. The boot log gives the real times and sizes.
4. With less motion, each thing is in its last state at once. CSS animations stop
   in `styles/motion.css`. A script asks `reduced()` first.

## Layout

| Path              | Contents                                                                    |
| ----------------- | --------------------------------------------------------------------------- |
| `src/pages/`      | One file for each view. `declaration/` is the page of a module or a type.   |
| `src/shell/`      | What stays on the screen: header, sidebar, search and "On this page".       |
| `src/term/`       | The terminal: its line, commands, prompt, history search and colours.       |
| `src/reader/`     | The reader that `docs` opens: the page, the panel and the keys.             |
| `src/fx/`         | The boot log, the text that decodes and the entry of the reader.            |
| `src/fonts/`      | The Nerd Font of the terminal, with only the characters that it needs.      |
| `src/components/` | Parts that the views use.                                                   |
| `src/lib/`        | Code with no view: the `main.wasm` wrapper, the model and the text helpers. |
| `src/styles/`     | The style sheet and the themes.                                             |
| `scripts/`        | `bun dev`, and the license file of the build.                               |
