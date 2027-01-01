# docs

Builds the API pages of a project, serves them on this computer and opens them.
It also checks that the declarations have doc comments. The pages and the check
read the Zig files only, so there is no other copy of the documentation to keep.

```bash
toolsx docs
```

## On the pages

The pages look like a manual page from an old web site, in a terminal. The
[reader](#the-reader) has a layout of its own, for long text. A theme changes
only the colours.

- **Terminal.** The first page is a window with a real terminal
  ([xterm.js](https://xtermjs.org/)), and `` ` `` opens it on each other
  page. A module or a type is a directory: `ls`, `cd`, `tree` and `pwd` move in
  them. `cat` opens a declaration in the editor. `sig`, `example` and `src` print
  one, `man` opens its page, and `grep` finds lines in the source. `help` lists
  the commands, and `help keys` lists the keys and what a click does. The red
  button of the window stops the server.
- **Folders.** Put the pointer on a folder of `ls` to see what is in it. Click it
  to go in and to show it in the editor. `⌘`-click opens it in the editor only.
- **Editor.** It opens beside the terminal, which then is a tall sidebar at the
  left. It has a tree of the project, the source of a name and the `.md` file of a
  module. It does not change files. `/` filters the names, `?` shows its keys, and
  `q` or `Esc` closes it. In a narrow window,
  `cat` prints the comment in the terminal.
- **Zoom.** `⌘+`, `⌘-` and `⌘0` change the size of the text in the terminal, the
  reader and the editor.
- **Your shell.** The prompt has your user name, the directory, the branch and
  the version of Zig. `↑` or `Ctrl+R` searches the commands that you typed in
  the terminal, and a grey suggestion comes from them. The server gives the user
  name and the branch only to a page at this computer.
- **Motion.** The first window powers on and prints a boot log, one time in each
  tab. A key or a click ends the log. Output prints line by line, and a key shows
  the rest at once. A beam draws the reader, and its headings start as signs.
  Nothing moves when the system asks for less motion.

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

## The reader

Type `docs` in the terminal of the first page. The window becomes larger and
shows the docs as a page. `docs fmt` opens one module.

- The page at the left is the `.md` file of one module.
- The panel at the right lists the modules, as one file for each.
- Select a name in the page to read its docs in the panel. The page does not
  move.
- The panel gives the signature, text, parameters, errors, example and source of
  the name.
- **On this page** lists the headings of the page. **Saved** lists the names that
  you saved.
- The bar at the bottom shows how far down the page you are.

| Key            | Action                           |
| -------------- | -------------------------------- |
| `j`, `k`       | Show the next or the last module |
| `/`            | Find a name                      |
| `Tab`, `Enter` | Select a name and open it        |
| `Esc`          | Close what is open               |
| `[`, `]`       | Go back or forward               |
| `m`            | Save the name                    |
| `q`            | Go back to the terminal          |

To change the size of the window, drag one of its edges. Double-click an edge to
get the first size again.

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
