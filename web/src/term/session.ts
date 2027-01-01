// One terminal for the whole visit: its screen stays while the page changes. It
// edits the line as fish does, with colours, a suggestion and completion.

import { FitAddon } from "@xterm/addon-fit";
import { WebglAddon } from "@xterm/addon-webgl";
import { Terminal } from "@xterm/xterm";
import type { Model } from "../lib/model";
import { keep, past } from "../lib/past";
import * as a from "./ansi";
import { type Search, draw, picked } from "./atuin";
import { theme } from "./palette";
import { CHEVRON, prompt } from "./prompt";
import { type Shell, complete, execute, isCommand, resolve, root } from "./shell";
import { trail } from "./tail";
import * as browser from "./tui";
import { readEnv } from "../lib/env";

// The cell of the reader's Ghostty window, in CSS pixels.
const CELL_WIDTH = 9;
const FONT = '"Martian Nerd"';

export const host = document.createElement("div");
host.className = "term-host";

let term: Terminal | undefined;
const fit = new FitAddon();
let model: Model;
let cwd = "";
let line = "";
let at = 0;
/** The row of the cursor in the input, from its first row. */
let row = 0;
let menu: { head: string; found: string[]; at: number } | undefined;
let search: Search | undefined;
let app: browser.Tui | undefined;
/** The last command, which the title of the window shows. */
let ran = "";
let closing = false;
let onExit = () => {};
let onState = (_: State) => {};

export type State = { title: string; big: boolean };

/** `/Volumes/Code/zig/stdx` shows as `/V/C/z/stdx`, as fish titles a window. */
function folder() {
	const parts = (readEnv().dir || root(model)).split("/");
	const short = parts.map((part, at) => (at < parts.length - 1 ? part.slice(0, 1) : part));
	return [short.join("/"), ...cwd.split(".").slice(1)].join("/");
}

/** Tells the window its title: the program that runs, or the command and place. */
function tell() {
	let title = `${line || ran} ${folder()}`.trim();
	if (app) title = `docs ${app.selected}`;
	else if (search) title = `atuin ${folder()}`;
	onState({ title, big: !!app });
}

/** `stdx.fmt` shows as `stdx/fmt`. */
const short = () => cwd.replaceAll(".", "/");

// A terminal in a new box can stay at an old scroll position, and does not move
// from it. A change of its size, a drawing, and the change back make it measure
// again. The drop-down does not draw before its 160 ms of coming in.
const toEnd = () => {
	setTimeout(() => term!.resize(term!.cols, term!.rows - 1), 220);
	setTimeout(() => {
		fit.fit();
		term!.scrollToBottom();
	}, 320);
};

const write = (text: string) => term!.write(text.replaceAll("\n", "\r\n"));

const suggestion = () =>
	line && at === line.length
		? (past().findLast((each) => each.line.startsWith(line) && each.line !== line)?.line ?? "")
		: "";

/** The line in the colours of fish. */
function coloured() {
	const [command = "", ...rest] = line.split(/(\s+)/);
	const head = command && !isCommand(command) ? a.red(command) : a.bold(command);
	const words = rest.map((word) => {
		if (!word.trim()) return word;
		return a.cyan(resolve(model, cwd, word) ? a.underline(word) : word);
	});
	return head + words.join("");
}

/** Draws the input line again, with what is below it. */
function render(final = false) {
	const size = term!.cols;
	const ghost = final ? "" : suggestion().slice(line.length);
	let out = `${row ? `\x1b[${row}A` : ""}\r\x1b[J${CHEVRON}${coloured()}${a.grey(ghost)}`;
	const length = 2 + line.length + ghost.length;
	// A full last row leaves the cursor at its edge, so go on to the next one.
	if (length % size === 0) out += " \r\x1b[K";
	let end = Math.floor(length / size);
	if (menu && !final) {
		const wide = Math.max(...menu.found.map((each) => each.length)) + 3;
		const across = Math.max(1, Math.floor(size / wide));
		// A window of a few rows around the selected name.
		const rows = Math.ceil(menu.found.length / across);
		const first = Math.max(0, Math.min(Math.floor(menu.at / across) - 3, rows - 6));
		for (let r = first; r < Math.min(rows, first + 6); r++) {
			const names = menu.found.slice(r * across, (r + 1) * across).map((each, column) => {
				const selected = r * across + column === menu!.at;
				return a.pad(selected ? `\x1b[7m${each}\x1b[0m` : each, wide);
			});
			out += `\n${names.join("")}`;
			end++;
		}
	}
	if (final) {
		row = 0;
		return write(out);
	}
	const target = 2 + at;
	row = Math.floor(target / size);
	if (end > row) out += `\x1b[${end - row}A`;
	out += `\r${target % size ? `\x1b[${target % size}C` : ""}`;
	write(out);
}

function ask() {
	line = "";
	at = 0;
	row = 0;
	menu = undefined;
	write(`${prompt(short(), term!.cols)}\n`);
	render();
	tell();
}

function openTui(path: string) {
	const opened = browser.tui(model, path, () => {
		if (app === opened) drawTui();
	});
	app = opened;
	// The other screen, no cursor, and the pointer, clicks and wheel of the mouse.
	write("\x1b[?1049h\x1b[?25l\x1b[?1003h\x1b[?1006h");
	drawTui();
}

function drawTui() {
	app!.size = { columns: term!.cols, rows: term!.rows };
	term!.write(browser.draw(app!));
	tell();
}

function closeTui() {
	app = undefined;
	write("\x1b[?1003l\x1b[?1006l\x1b[?25h\x1b[?1049l\n");
	ran = "";
	tell();
	// The prompt comes when the window is small again, so its right end fits.
	closing = true;
	setTimeout(() => {
		closing = false;
		fit.fit();
		ask();
	}, 340);
}

function tuiKey(data: string) {
	const result = browser.key(app!, data);
	if (result === "draw") return drawTui();
	if (result === "none") return;
	closeTui();
	if (result !== "quit") location.hash = result.man;
}

function submit(next = line) {
	line = next;
	at = line.length;
	render(true);
	if (line.trim()) keep(line.trim(), cwd);
	ran = line.trim();
	let cleared = false;
	let wanted = "";
	const shell: Shell = {
		model,
		cwd,
		size: term!.cols,
		past: past().map((each) => each.line),
		cd: (path) => {
			cwd = path;
		},
		clear: () => {
			cleared = true;
		},
		exit: onExit,
		tui: (path) => {
			wanted = path;
		},
	};
	const out = execute(shell, line);
	if (wanted) {
		line = "";
		write("\n");
		return openTui(wanted);
	}
	if (cleared) term!.reset();
	else write(`\n${out ? `${out}\n` : ""}\n`);
	ask();
}

const set = (next: string, cursor = next.length) => {
	line = next;
	at = cursor;
	render();
	tell();
};

function tab(back: boolean) {
	if (!menu) {
		const { head, typed, found } = complete(model, cwd, line);
		if (!found.length) return;
		let same = found[0];
		for (const word of found)
			while (!word.toLowerCase().startsWith(same.toLowerCase())) same = same.slice(0, -1);
		if (found.length === 1) return set(head + found[0]);
		menu = { head, found, at: -1 };
		return set(head + (same.length > typed.length ? same : typed));
	}
	const size = menu.found.length;
	menu.at = menu.at < 0 ? (back ? size - 1 : 0) : (menu.at + (back ? size - 1 : 1)) % size;
	set(menu.head + menu.found[menu.at]);
}

function openSearch() {
	search = { query: line, at: 0 };
	write("\x1b[?1049h");
	write(draw(search, term!.cols, term!.rows));
	tell();
}

function searchKey(key: string) {
	const state = search!;
	const close = () => {
		search = undefined;
		write("\x1b[?1049l");
		tell();
	};
	const count = past().length;
	if (key === "\x1b[A" || key === "\x12") state.at = Math.min(count - 1, state.at + 1);
	else if (key === "\x1b[B") {
		if (state.at === 0) return close();
		state.at--;
	} else if (key === "\r") {
		const next = picked(state);
		close();
		return submit(next);
	} else if (key === "\t" || key === "\x1b[C") {
		const next = picked(state);
		close();
		return set(next);
	} else if (key === "\x1b" || key === "\x03") return close();
	else if (key === "\x7f") Object.assign(state, { query: state.query.slice(0, -1), at: 0 });
	else if (key >= " ") Object.assign(state, { query: state.query + key, at: 0 });
	write(draw(state, term!.cols, term!.rows));
}

const before = () => line.slice(0, at);
const after = () => line.slice(at);

function input(data: string) {
	const key = data.replace("\x1bO", "\x1b[");
	if (closing) return;
	if (app) return tuiKey(key);
	if (search) return searchKey(key);
	if (key === "\t") return tab(false);
	if (key === "\x1b[Z") return tab(true);
	menu = undefined;
	if (key === "\r") return submit();
	if (key === "\x7f") return set(before().slice(0, -1) + after(), Math.max(0, at - 1));
	if (key === "\x1b[3~") return set(before() + after().slice(1), at);
	if (key === "\x1b[D" || key === "\x02") return set(line, Math.max(0, at - 1));
	if (key === "\x1b[C" || key === "\x1b[F" || key === "\x05") {
		const found = suggestion();
		if (found) return set(found);
		return set(line, key === "\x1b[C" ? Math.min(line.length, at + 1) : line.length);
	}
	if (key === "\x1b[H" || key === "\x01") return set(line, 0);
	if (key === "\x1bb" || key === "\x1b[1;3D") return set(line, before().replace(/\S*\s*$/, "").length);
	if (key === "\x1bf" || key === "\x1b[1;3C")
		return set(line, line.length - after().replace(/^\s*\S*/, "").length);
	if (key === "\x17") {
		const kept = before().replace(/\S*\s*$/, "");
		return set(kept + after(), kept.length);
	}
	if (key === "\x15") return set(after(), 0);
	if (key === "\x0b") return set(before(), at);
	if (key === "\x03") {
		render(true);
		write("^C\n\n");
		return ask();
	}
	if (key === "\x0c") {
		term!.reset();
		write(`${prompt(short(), term!.cols)}\n`);
		row = 0;
		return render();
	}
	if (key === "\x12" || key === "\x1b[A") return openSearch();
	if (!line && (key === "`" || key === "\x1b")) return onExit();
	if (key.startsWith("\x1b")) return;
	const text = key.replace(/[\x00-\x1f]/g, " ");
	set(before() + text + after(), at + text.length);
}

function follow(uri: string) {
	const [kind, ...rest] = uri.split(":");
	const value = rest.join(":");
	// The TUI reads the mouse, and follows its own links.
	if (app) return;
	if (kind === "page") location.hash = value;
	else if (kind === "run" && !search) submit(value);
}

async function start() {
	await Promise.all([
		document.fonts.load(`13px ${FONT}`),
		document.fonts.load(`bold 13px ${FONT}`),
		// The prompt needs the names from the server.
		import("../lib/env").then((env) => env.ready),
	]);
	const pen = document.createElement("canvas").getContext("2d")!;
	pen.font = `100px ${FONT}`;
	const size = (CELL_WIDTH * 100) / pen.measureText("M").width;
	const next = new Terminal({
		allowTransparency: true,
		allowProposedApi: true,
		cursorStyle: "bar",
		cursorWidth: 2,
		cursorInactiveStyle: "bar",
		fontFamily: `${FONT}, monospace`,
		fontSize: size,
		lineHeight: 1,
		scrollback: 5000,
		theme: theme(),
		linkHandler: { activate: (_, uri) => follow(uri), allowNonHttpProtocols: true },
	});
	next.loadAddon(fit);
	next.open(host);
	try {
		const webgl = new WebglAddon();
		webgl.onContextLoss(() => webgl.dispose());
		next.loadAddon(webgl);
	} catch {
		// Without WebGL the terminal draws with elements.
	}
	// `⌘K` is for the search of the page.
	next.attachCustomKeyEventHandler((event) => !(event.metaKey && event.key === "k"));
	addEventListener("themechange", () => void (next.options.theme = theme()));
	term = next;
	fit.fit();
	trail(next, host.querySelector<HTMLElement>(".xterm-screen")!);
	next.onData(input);
	new ResizeObserver(() => {
		if (!host.isConnected || !host.clientHeight) return;
		fit.fit();
		term!.scrollToBottom();
		row = Math.floor((2 + at) / next.cols);
		if (search) write(draw(search, next.cols, next.rows));
		if (app) drawTui();
	}).observe(host);
	ask();
	next.focus();
}

let starting: Promise<void> | undefined;

type Mount = { model: Model; onExit: () => void; onState: (state: State) => void };

/** Puts the terminal in `box`. The first call makes it. */
export async function mount(box: HTMLElement, options: Mount) {
	({ model, onExit, onState } = options);
	cwd ||= root(model);
	box.append(host);
	await (starting ??= start());
	fit.fit();
	toEnd();
	term!.focus();
	tell();
}

/** Goes to a directory, as `cd` does, without a line on the screen. */
export function moveTo(path: string) {
	if (path === cwd) return;
	cwd = path;
	if (!term || app || search) return;
	write(`${row ? `\x1b[${row}A` : ""}\x1b[1A\r\x1b[J${prompt(short(), term.cols)}\n`);
	row = 0;
	render();
}
