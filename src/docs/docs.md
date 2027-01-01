# docs

Builds the API pages of a project, serves them on this computer and opens them.
It also checks that the declarations have doc comments. The pages and the check
read the Zig files only, so there is no other copy of the documentation to keep.

```bash
toolsx docs
```

## On the pages

The pages look like a manual page from an old web site, in a terminal. A theme
changes only the colours.

- **Terminal.** The first page is a window with a real terminal
  ([xterm.js](https://xtermjs.org/)), and `` ` `` opens it on each other
  page. A module or a type is a directory: `ls`, `cd`, `tree` and `pwd` move in
  them. `cat`, `sig`, `example` and `src` print a declaration, `man` opens its
  page, and `grep` finds lines in the source. `help` lists the commands. The
  red button of the window stops the server.
- **TUI.** `docs`, or `toolsx docs`, opens a full-screen program in the terminal:
  the names in a tree, and the docs, source and examples of the selected one.
  The arrows or the mouse move in it, `/` filters, `o` opens the manual page and
  `q` quits.
- **Your shell.** The prompt has your user name, the directory, the branch and
  the version of Zig. `↑` or `Ctrl+R` searches the commands that you typed in
  the terminal, and a grey suggestion comes from them. The page cannot run a
  fish function, but `help <name>` shows its help. The server reads the names and
  the `__help_` lines from `~/.config/fish/functions`, and gives them only to a
  page at this computer.

- **Keys.** The keys of `less`: `j`, `k`, `d`, `u`, `f`, `b`, `g` and `G`.
  Press `h` or `?` for all keys and commands.
- **Find.** `/` finds text in the page, and `n` and `N` go to the matches.
- **Command line.** `:` opens it, and `Tab` completes. Such as `:man parseBool`,
  `:theme nord`, `:index`, `:marks`, `:history`, `:random` and `:quit`.
- **Links by keys.** `o` puts a label on each link in view. Type a label to open
  its link.
- **Marks and history.** `m` marks a page. The browser holds the marks and the
  last 50 pages.
- **Index.** Each public name, from A to Z.
- **Search.** `⌘K`, `Ctrl+K` or `s`. It finds each public declaration by name,
  path, tag or summary.
- **Sidebar.** Each module, and the types of the current module. The filter finds
  any declaration.
- **Types beside the page.** A click on the name of a type shows it in a panel.
  `⌘` or `Ctrl` with the click opens its page.
- **Names in code are links**, when the name has a page. Hold the pointer on one
  to see its signature, text, fields or parameters, and errors.
- **Fields.** Each field and parameter has its code beside its comment. A field
  with a default value shows it. A `## Defaults` part of an overview also shows on
  the **Reference** tab.
- **Examples.** A tab starts with one whole task from the overview. Then it shows
  each example with the comment and the errors of its declaration. It also lists
  the names that have no example.
- **One page for a module or a type.** Its functions, constants and error sets
  are on that page, in full. A module with an overview also has a **Guide** tab.
  Only the modules of the project have one.
- **Source.** The file name of a declaration, or `v`, shows its file.
- **Themes.** The menu at the top lists them. `moss` is the usual one. The dot
  picture does not move when the system asks for less motion.
- **Tags.** A line of a doc comment with only words such as `#parsing` is a line
  of tags. A tag is a button that shows each declaration with that tag. A page with
  tags also has a "Related" list.
- **Modules.** The page of a module links to the module before it and after it.

Zig joins the `//!` comment of a file with a `///` comment that follows it with no
code between them. Then the tags of that declaration show on the module too.

```zig
/// Reads a duration, such as "5s".
///
/// #parsing #time
```

## Check the doc comments

```bash
toolsx docs --check
```

To check one file or directory:

```bash
toolsx docs --check src/zon
```

It exits with 1 when a `.reject` rule is broken or a file does not parse. It does
not read test files or `build.zig`.

| Rule              | Finds                                                        | Default   |
| ----------------- | ------------------------------------------------------------ | --------- |
| `module_comment`  | A file without a `//!` comment                               | `.reject` |
| `declarations`    | A public function, type, constant or variable without `///`  | `.reject` |
| `members`         | A field, enum tag or error name of a public type without one | `.warn`   |
| `parameters`      | A parameter of a public function without one                 | `.warn`   |
| `private_globals` | A private constant or variable of a file without one         | `.allow`  |
| `examples`        | A public function or type without a code block               | `.allow`  |

An import, and a name that comes from an import, needs no comment. The check does
not judge the words of a comment.

## Config file

`.tools.docs.rules` of `toolsx.zon` gives the levels. `toolsx init` writes them.
In a list of rules, a rule that is left out is `.allow`.

To run the check in `toolsx check`, add `.docs` to
`.tools.check.tools_to_run_in_order`.

## An exception

Put this on the line, or the line above. The reason is required.

```zig
// docs:allow declarations: std calls it by this name
```
