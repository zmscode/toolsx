// The commands of the terminal. A module or a type is a directory, and each other
// declaration is a file in it.

import { describe } from "../lib/describe";
import { examples } from "../lib/examples";
import { isDirectory, look, members } from "../lib/kinds";
import { marks, visited } from "../lib/marks";
import { type Entry, type Model, parse, search } from "../lib/model";
import { quit } from "../lib/quit";
import { THEMES, saveTheme } from "../lib/themes";
import * as zig from "../lib/zig";
import * as a from "./ansi";
import { row, section, title } from "./help";

export type Shell = {
	model: Model;
	cwd: string;
	/** The width of the screen in cells. */
	size: number;
	past: string[];
	cd: (path: string) => void;
	clear: () => void;
	exit: () => void;
	/** Shows a name in the editor. False when there is no room for one. */
	open: (path: string) => boolean;
	/** Opens the docs reader at a name. */
	docs: (path: string) => void;
};

const LINES_MAX = 60;

export const root = (model: Model) => model.entries[0].path;

/** The declaration of a name: from here, from the top, or else none. */
export function resolve(model: Model, cwd: string, name = ""): Entry | undefined {
	if (name === "" || name === ".") return model.byPath.get(cwd);
	if (name === "/" || name === "~") return model.byPath.get(root(model));
	if (/^~?\//.test(name)) return resolve(model, root(model), name.replace(/^~?\//, ""));
	if (name.startsWith("..")) {
		const parent = cwd.slice(0, cwd.lastIndexOf(".")) || cwd;
		return resolve(model, parent, name.slice(2).replace(/^\//, ""));
	}
	const path = name.replaceAll("/", ".").replace(/^\.|\.$/g, "");
	return (
		model.byPath.get(`${cwd}.${path}`) ??
		model.byPath.get(path) ??
		model.byPath.get(`${root(model)}.${path}`)
	);
}

/** A name with its icon. A click goes in, or opens it. */
function named(model: Model, item: Entry, text = item.name) {
	const directory = isDirectory(model, item);
	const { icon, ansi } = look(item);
	const name = directory ? `${a.bold(a.paint(ansi)(text))}${a.grey("/")}` : a.paint(ansi)(text);
	const uri = directory ? `dir:${item.path}` : `run:cat ${item.path}`;
	return a.link(`${a.paint(ansi)(icon)} ${name}`, uri);
}

/** As `eza -l`, which your `ls` is. A narrow window has the counts and names only. */
function ls(shell: Shell, name: string) {
	const item = resolve(shell.model, shell.cwd, name);
	if (!item) return a.red(`ls: ${name}: no such name`);
	const found = shell.model.children.get(item.path) ?? [item];
	const narrow = shell.size < 72;
	const wide = Math.max(4, ...found.map((each) => each.name.length)) + 5;
	const count = (each: Entry) => {
		const size = members(shell.model, each).length;
		return size ? a.bold(a.green(String(size).padStart(4))) : a.grey("   -");
	};
	const rows = found.map((each) => {
		if (narrow) return `${count(each)}  ${named(shell.model, each)}`;
		const kind = a.paint(look(each).ansi)(each.kind.padEnd(8));
		const summary = a.cut(each.summary, shell.size - wide - 18);
		return `${kind}  ${count(each)}  ${a.pad(named(shell.model, each), wide)}${a.grey(summary)}`;
	});
	const head = (text: string) => a.underline(a.yellow(text));
	const heads = narrow
		? `${head("Items")} ${head("Name")}`
		: `${a.pad(head("Kind"), 10)}${head("Items")} ${a.pad(head("Name"), wide)}${head("About")}`;
	const counts = new Map<string, number>();
	for (const each of found) counts.set(each.kind, (counts.get(each.kind) ?? 0) + 1);
	const total = [...counts].map(([kind, n]) => `${n} ${kind}${n === 1 || kind === "errors" ? "" : "s"}`).join(", ");
	const hidden = narrow ? ". Widen for more." : "";
	return [heads, ...rows, a.grey(a.cut(`${total}${hidden}`, shell.size))].join("\n");
}

function tree(shell: Shell, name: string) {
	const item = resolve(shell.model, shell.cwd, name);
	if (!item) return a.red(`tree: ${name}: no such name`);
	const out = [a.bold(item.path)];
	const walk = (path: string, indent: string, depth: number) => {
		const found = (shell.model.children.get(path) ?? []).filter((each) =>
			isDirectory(shell.model, each),
		);
		found.forEach((each, at) => {
			const last = at === found.length - 1;
			out.push(a.grey(`${indent}${last ? "└── " : "├── "}`) + named(shell.model, each));
			if (depth < 2) walk(each.path, `${indent}${last ? "    " : "│   "}`, depth + 1);
		});
	};
	walk(item.path, "", 1);
	return out.join("\n");
}

// The parts of one declaration that `cat`, `sig`, `src` and `example` print.
function part(shell: Shell, command: string, name: string) {
	const item = name ? resolve(shell.model, shell.cwd, name) : undefined;
	if (!item) return a.red(`${command}: ${name || "a name is necessary"}: no such name`);
	const of = describe(item.index, shell.model, item.path);
	const signature = of.signature ? a.code(of.signature, "") : "";
	if (command === "sig") return signature || a.code(of.source, "");
	if (command === "src") return a.code(of.source, "");
	if (command === "example") {
		const [found] = examples(shell.model, [item]).found;
		const blocks = [...parse(of.docs).querySelectorAll("pre")].map((block) => block.innerHTML);
		if (!found && !blocks.length) return a.grey(`example: ${item.name} has no example`);
		return [...blocks, of.example].filter(Boolean).map((html) => a.code(html)).join("\n\n");
	}
	const size = Math.min(shell.size, 100);
	const out = [signature, of.docs ? a.comment(of.docs, size) : a.grey("No comment.")];
	const errors = of.failures.map(({ name: error, cause }) =>
		row(a.red(error || "other errors"), parse(cause).textContent ?? "", size),
	);
	if (errors.length) out.push([a.bold(a.yellow("ERRORS")), ...errors].join("\n"));
	out.push(a.link(a.blue("open the page →"), `page:${item.path}`));
	return out.filter(Boolean).join("\n\n");
}

/** Looks in the source of each file under the directory. */
function grep(shell: Shell, word: string) {
	if (!word) return a.red("grep: a word is necessary");
	const under = shell.model.entries.filter(
		(item) => item.path === shell.cwd || item.path.startsWith(`${shell.cwd}.`),
	);
	// A name can be one of `std`, and its file is not part of the project.
	const files = new Set(
		under.map((item) => zig.file(item.index)).filter((file) => !file.startsWith("std/")),
	);
	const out: string[] = [];
	const wanted = word.toLowerCase();
	for (const file of files) {
		const index = zig.findFile(file);
		if (index === null || out.length > LINES_MAX) continue;
		const lines = parse(zig.source(index)).textContent!.split("\n");
		lines.forEach((text, at) => {
			const start = text.toLowerCase().indexOf(wanted);
			if (start < 0) return;
			const end = start + word.length;
			const marked = text.slice(0, start) + a.bold(a.red(text.slice(start, end))) + text.slice(end);
			const place = `${a.magenta(file)}:${a.green(String(at + 1))}`;
			out.push(`${a.link(place, `page:src/${file}`)}: ${marked.trim()}`);
		});
	}
	if (!out.length) return a.grey(`grep: nothing has "${word}"`);
	const more = out.length > LINES_MAX ? [a.grey("and more lines")] : [];
	return [...out.slice(0, LINES_MAX), ...more].join("\n");
}

function apropos(shell: Shell, word: string) {
	const found = search(shell.model, word);
	if (!word || !found.length) return `${word || "a word is necessary"}: nothing appropriate`;
	return found
		.slice(0, 20)
		.map((item) => {
			const name = a.link(a.bold(item.path), `run:cat ${item.path}`);
			return `${name} ${a.grey(a.cut(`- ${item.summary}`, shell.size - item.path.length - 1))}`;
		})
		.join("\n");
}

const paths = (list: string[], none: string) =>
	list.length ? list.map((path) => a.link(path, `run:cat ${path}`)).join("\n") : a.grey(none);

type Command = { use: string; about: string; example: string; run: (shell: Shell, argument: string) => string };

const done = () => "";

export const SHELL: Record<string, Command> = {
	docs: {
		use: "docs [name]",
		about: "Read the docs, as a page. Also `toolsx docs`.",
		example: "docs fmt",
		run(shell, name) {
			const item = resolve(shell.model, shell.cwd, name) ?? search(shell.model, name)[0];
			if (!item) return a.red(`docs: ${name}: no such name`);
			shell.docs(item.path);
			return "";
		},
	},
	ls: { use: "ls [dir]", about: "List the names in a directory.", example: "ls math", run: ls },
	cd: {
		use: "cd [dir]",
		about: "Go to a module or a type. `..` goes up.",
		example: "cd fmt",
		run(shell, name) {
			const item = resolve(shell.model, shell.cwd, name || "~") ?? search(shell.model, name)[0];
			if (!item) return a.red(`cd: ${name}: no such directory`);
			if (!isDirectory(shell.model, item)) return a.red(`cd: ${name}: not a directory`);
			shell.cd(item.path);
			return "";
		},
	},
	tree: { use: "tree [dir]", about: "Show the directories, two deep.", example: "tree Io", run: tree },
	pwd: { use: "pwd", about: "Show where you are.", example: "pwd", run: (shell) => shell.cwd },
	cat: {
		use: "cat name",
		about: "Open it in the editor beside you.",
		example: "cat Io",
		run(shell, name) {
			const item = name ? resolve(shell.model, shell.cwd, name) : undefined;
			return item && shell.open(item.path) ? "" : part(shell, "cat", name);
		},
	},
	sig: { use: "sig name", about: "Print the signature.", example: "sig fmt.parseBool", run: (s, v) => part(s, "sig", v) },
	example: { use: "example name", about: "Print the examples.", example: "example math.Histogram", run: (s, v) => part(s, "example", v) },
	src: { use: "src name", about: "Print the source.", example: "src fmt.parseBool", run: (s, v) => part(s, "src", v) },
	man: {
		use: "man name",
		about: "Open the manual page.",
		example: "man math.Histogram",
		run(shell, name) {
			const item = resolve(shell.model, shell.cwd, name) ?? search(shell.model, name)[0];
			if (!item) return `No manual entry for ${name}`;
			location.hash = item.path;
			return "";
		},
	},
	grep: { use: "grep word", about: "Find lines in the source from here down.", example: "grep overflow", run: grep },
	apropos: { use: "apropos word", about: "Search names and summaries.", example: "apropos duration", run: apropos },
	random: {
		use: "random",
		about: "Print one name by chance.",
		example: "random",
		run(shell) {
			const { entries } = shell.model;
			return part(shell, "cat", entries[Math.floor(Math.random() * entries.length)].path);
		},
	},
	history: {
		use: "history",
		about: "List your commands.",
		example: "history",
		run: (shell) => shell.past.map((line, at) => `${a.grey(String(at + 1).padStart(5))}  ${line}`).join("\n"),
	},
	recent: { use: "recent", about: "List the pages that you opened.", example: "recent", run: () => paths(visited(), "You did not open a page yet.") },
	marks: { use: "marks", about: "List the marked pages.", example: "marks", run: () => paths(marks(), "No page has a mark.") },
	theme: {
		use: "theme [name]",
		about: "Change the colours.",
		example: "theme gruvbox",
		run(_, name) {
			if (THEMES.includes(name)) {
				saveTheme(name);
				return "";
			}
			return THEMES.map((each) => a.link(each, `run:theme ${each}`)).join("\n");
		},
	},
	help: { use: "help [name]", about: "Show this list, or help for one name.", example: "help cd", run: help },
	clear: { use: "clear", about: "Empty the screen. Also `Ctrl+L`.", example: "clear", run: (shell) => (shell.clear(), done()) },
	exit: { use: "exit", about: "Close the terminal.", example: "exit", run: (shell) => (shell.exit(), done()) },
	quit: { use: "quit", about: "Stop the docs server.", example: "quit", run: () => (void quit(), done()) },
};

// Your own names for commands, as in your fish configuration.
const ALIASES: Record<string, string> = { c: "clear", z: "cd", bat: "cat", tui: "docs", toolsx: "docs" };

const SECTIONS: [string, string[]][] = [
	["MOVE", ["docs", "ls", "cd", "tree", "pwd"]],
	["READ", ["cat", "sig", "example", "src", "man"]],
	["FIND", ["grep", "apropos", "random"]],
	["KEEP", ["history", "recent", "marks"]],
	["SCREEN", ["theme", "help", "clear", "exit", "quit"]],
];

/** What `help keys` prints: each key and each use of the pointer. */
const KEYS: [string, [string, string][]][] = [
	[
		"THE LINE",
		[
			["tab, shift-tab", "complete a command or a name, and go through the choices"],
			["→ or ctrl-e", "take the grey suggestion, or go to the end"],
			["ctrl-a", "go to the start"],
			["alt-← alt-→", "go one word back or on"],
			["ctrl-w", "delete the word before the cursor"],
			["ctrl-u, ctrl-k", "delete all before or after the cursor"],
			["ctrl-c", "leave the line"],
		],
	],
	[
		"HISTORY",
		[
			["↑ or ctrl-r", "search the commands that you typed"],
			["enter", "run the selected command"],
			["tab", "put it on the line, to change it"],
		],
	],
	[
		"THE WINDOW",
		[
			["cmd + and cmd -", "make the text larger or smaller"],
			["cmd 0", "go back to the first size"],
			["ctrl-l", "empty the screen"],
			["cmd-k", "search all names"],
			["esc or `", "close the editor, or the drop-down"],
		],
	],
	[
		"THE POINTER",
		[
			["hover a folder", "see what is in it"],
			["click a folder", "go in, and show it beside the terminal"],
			["cmd-click", "open it in the editor"],
			["drag an edge", "change the size of the window"],
		],
	],
	[
		"THE EDITOR",
		[
			["j k, d u", "one line, or half a screen, down and up"],
			["g G", "go to the top or the end"],
			["q or esc", "close it"],
		],
	],
	[
		"THE DOCS READER",
		[
			["j k", "next file, last file"],
			["/", "find a name"],
			["[ ]", "back and on"],
			["m", "save the name"],
			["esc, q", "back, quit"],
		],
	],
];

/** `help`, `help keys`, or the help of one command. */
function help(shell: Shell, name: string): string {
	const size = Math.min(shell.size, 110);
	const run = (line: string, text = line) => a.link(a.cyan(text), `run:${line}`);
	if (name === "keys") {
		const out = [title("keys", "what each key and click does")];
		for (const [heading, keys] of KEYS)
			out.push(section(heading), ...keys.map(([key, text]) => row(a.red(key), text, size, 18)));
		return out.join("\n");
	}
	if (name) {
		const own = ALIASES[name] ?? name;
		if (!Object.hasOwn(SHELL, own)) return a.red(`help: ${name}: no help for this name`);
		const { use, about: text, example } = SHELL[own];
		return [title(own, text), section("USAGE"), `  ${a.cyan(use)}`, section("EXAMPLE"), `  ${run(example)}`].join("\n");
	}
	const out = [title(root(shell.model), "read the API as you use your shell")];
	for (const [heading, names] of SECTIONS) {
		out.push(section(heading));
		for (const each of names) {
			const { use, about: text, example } = SHELL[each];
			const more = size < 90 ? "" : `  ${a.grey("e.g.")} ${run(example)}`;
			out.push(row(run(`help ${each}`, use), a.pad(text, 44) + more, size));
		}
	}
	out.push(`\n${a.grey("For the keys and the pointer:")} ${run("help keys")}`);
	return out.join("\n");
}

/** Whether the first word of a line is a command here. */
export const isCommand = (name: string) => Object.hasOwn(SHELL, ALIASES[name] ?? name);

export function execute(shell: Shell, line: string): string {
	const [typed, ...rest] = line.trim().split(/\s+/);
	if (!typed) return "";
	const name = ALIASES[typed] ?? typed;
	if (!Object.hasOwn(SHELL, name)) return `fish: Unknown command: ${typed}`;
	// `toolsx docs fmt` is `docs fmt`.
	if (typed === "toolsx" && rest[0] === "docs") rest.shift();
	if (rest.includes("-h") || rest.includes("--help")) return help(shell, name);
	return SHELL[name].run(shell, rest.join(" "));
}

/** The words that can take the place of the last word of `line`. */
export function complete(model: Model, cwd: string, line: string) {
	const words = line.split(" ");
	const start = words.pop()!;
	const head = words.length ? `${words.join(" ")} ` : "";
	const names = words.length && words[0] !== "theme" && words[0] !== "help";
	const slash = names ? Math.max(start.lastIndexOf("."), start.lastIndexOf("/")) + 1 : 0;
	const before = start.slice(0, slash);
	const directory = before ? resolve(model, cwd, before.slice(0, -1))?.path : cwd;
	let choices: string[];
	if (!words.length) choices = Object.keys(SHELL);
	else if (words[0] === "theme") choices = THEMES;
	else if (words[0] === "help") choices = [...Object.keys(SHELL), "keys"];
	else choices = (model.children.get(directory ?? "") ?? []).map((item) => item.name);
	const typed = start.slice(slash).toLowerCase();
	const found = choices.filter((word) => word.toLowerCase().startsWith(typed));
	return { head: head + before, typed: start.slice(slash), found };
}
