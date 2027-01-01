// One terminal for the whole visit: its screen stays while the page changes. It
// edits the line as fish does, with colours, a suggestion and completion.

import { WebglAddon } from "@xterm/addon-webgl";
import { type IDecoration, Terminal } from "@xterm/xterm";
import type { Model } from "../lib/model";
import { zoom } from "../lib/zoom";
import type { Point } from "../shell/Hover";
import { keep, past } from "../lib/past";
import * as a from "./ansi";
import { type Search, draw, picked } from "./atuin";
import { theme } from "./palette";
import { print } from "./print";
import { CHEVRON, prompt } from "./prompt";
import { type Shell, complete, execute, isCommand, resolve, root } from "./shell";
import { trail } from "./tail";
import { readEnv } from "../lib/env";

// The cell of the reader's Ghostty window, in CSS pixels.
const CELL_WIDTH = 9;
const FONT = '"Martian Nerd"';

export const host = document.createElement("div");
host.className = "term-host";

let term: Terminal | undefined;
/** Writes the rest of the output, while it still comes in. */
let hurry: (() => void) | undefined;
/** The times at the right ends of the prompts. */
let clocks: IDecoration[] = [];
let model: Model;
let cwd = "";
let line = "";
let at = 0;
/** The row of the cursor in the input, from its first row. */
let row = 0;
let menu: { head: string; found: string[]; at: number } | undefined;
let search: Search | undefined;
/** The name that the docs reader shows, while it is open. */
let reading: string | null = null;
/** The name that the editor beside the terminal shows, while it is open. */
let side: string | null = null;
/** The directory of `ls` that the pointer is on. */
let peek: Point | null = null;
let dock = () => false;
/** The size of the text at no zoom, in CSS pixels. */
let size = 13;
/** The last command, which the title of the window shows. */
let ran = "";
let closing = false;
let onExit = () => {};
let onState = (_: State) => {};

export type State = {
	title: string;
	big: boolean;
	reading: string | null;
	side: string | null;
	peek: Point | null;
};

/** `/Volumes/Code/zig/stdx` shows as `~/stdx`, which is short. */
function folder() {
	const project = (readEnv().dir || root(model)).split("/").pop()!;
	return ["~", project, ...cwd.split(".").slice(1)].join("/");
}

/** Tells the window its title: the program that runs, or the command and place. */
function tell() {
	let title = `${line || ran} ${folder()}`.trim();
	if (reading !== null) title = `docs ${reading}`;
	else if (search) title = `atuin ${folder()}`;
	onState({ title, big: reading !== null, reading, side, peek });
}

/** `stdx.fmt` shows as `stdx/fmt`. */
const short = () => cwd.replaceAll(".", "/");

/** What xterm keeps to itself, which `refit` needs. */
type Renderer = {
	dimensions: { css: { cell: { width: number; height: number } } };
	_renderRows?: (start: number, end: number) => void;
};

const renderer = () => (term as unknown as { _core: { _renderService: Renderer } })._core._renderService;

/**
 * Draws now. A change of size empties the canvas, and xterm draws in the next
 * frame. That empty frame shows as flicker.
 */
const paint = () => renderer()._renderRows?.(0, term!.rows - 1);

/** Makes the grid fill its box, and draws it before the browser paints. */
function refit() {
	const cell = renderer().dimensions.css.cell;
	if (!cell.width || !cell.height || !host.clientWidth || !host.clientHeight) return;
	// All of the width: the scroll bar of xterm is over the text, as in macOS.
	const cols = Math.max(20, Math.floor(host.clientWidth / cell.width));
	const rows = Math.max(4, Math.floor(host.clientHeight / cell.height));
	if (cols === term!.cols && rows === term!.rows) return;
	term!.resize(cols, rows);
	paint();
}

// A terminal in a new box can stay at an old scroll position, and does not move
// from it. A change of its size, a drawing, and the change back make it measure
// again. The drop-down does not draw before its 160 ms of coming in.
const toEnd = () => {
	setTimeout(() => term!.resize(term!.cols, term!.rows - 1), 220);
	setTimeout(() => {
		refit();
		term!.scrollToBottom();
	}, 320);
};

const write = (text: string, then?: () => void) => term!.write(text.replaceAll("\n", "\r\n"), then);

/** The time of the prompt in the cursor's row: the `time` segment of starship. */
function stamp(time: string, taken: number) {
	// A round end and a space on each side of the time.
	const cells = time.length + 4;
	const marker = term!.registerMarker(0);
	const clock = marker && term!.registerDecoration({ marker, anchor: "right", width: cells });
	if (!clock) return;
	clocks.push(clock);
	clock.onRender((element) => {
		element.classList.add("prompt-clock");
		element.textContent = time;
		// No room: the window is narrower than the prompt and the time.
		if (taken + 1 + cells > term!.cols) element.style.display = "none";
	});
}

/** Writes a prompt. Its time stays at the right edge on each size of the window. */
function writePrompt() {
	const head = prompt(short(), term!.cols);
	const time = new Date().toLocaleTimeString("en-US");
	write(head, () => stamp(time, a.width(head)));
	write("\n");
}

/** Empties the screen, with the times on it. */
function wipe() {
	for (const clock of clocks) clock.dispose();
	clocks = [];
	term!.reset();
}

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
	writePrompt();
	render();
	tell();
}

/** The docs reader takes the window, and the keys. */
function openDocs(path: string) {
	reading = path;
	side = null;
	peek = null;
	term!.blur();
	tell();
}

/**
 * Shows a name in the editor. At the first one, the terminal goes to the left as
 * a sidebar, and lists its directory again at its new width.
 */
export function openSide(path: string) {
	const first = side === null;
	side = path;
	peek = null;
	tell();
	if (!first) return;
	closing = true;
	setTimeout(() => {
		closing = false;
		refit();
		hurry?.();
		wipe();
		writePrompt();
		row = 0;
		submit("ls", true);
		term!.focus();
	}, 340);
}

export function closeSide() {
	side = null;
	tell();
	setTimeout(() => {
		refit();
		term!.focus();
	}, 340);
}

/** `exit` closes the editor first, and then the terminal. */
const leave = () => (side === null ? onExit() : closeSide());

function point(next: Point | null) {
	if (next?.path === peek?.path) return;
	peek = next;
	tell();
}

/** The reader has another name open, which the title shows. */
export function read(path: string) {
	if (reading === null || reading === path) return;
	reading = path;
	tell();
}

/** Goes back to the shell. With `page`, goes on to the web page of that name. */
export function closeDocs(page?: string) {
	reading = null;
	ran = "";
	tell();
	if (page) location.hash = page;
	// The prompt comes when the window is small again, so its right end fits.
	closing = true;
	setTimeout(() => {
		closing = false;
		refit();
		ask();
		if (host.isConnected) term!.focus();
	}, 340);
}

/** With `quiet`, the command does not go into the history. */
function submit(next = line, quiet = false) {
	hurry?.();
	point(null);
	line = next;
	at = line.length;
	render(true);
	if (line.trim() && !quiet) keep(line.trim(), cwd);
	ran = quiet ? "" : line.trim();
	let cleared = false;
	let wanted = "";
	let opened = "";
	const shell: Shell = {
		model,
		cwd,
		size: term!.cols,
		past: past().map((each) => each.line),
		cd: (path) => {
			cwd = path;
			// The tree follows the terminal.
			if (side !== null) side = path;
		},
		clear: () => {
			cleared = true;
		},
		exit: leave,
		open: (path) => {
			if (!dock()) return false;
			opened = path;
			return true;
		},
		docs: (path) => {
			wanted = path;
		},
	};
	const out = execute(shell, line);
	if (wanted) {
		line = "";
		write("\n\n");
		return openDocs(wanted);
	}
	if (cleared) {
		wipe();
		return ask();
	}
	hurry = print(`\n${out ? `${out}\n` : ""}\n`, write, () => {
		hurry = undefined;
		ask();
	});
	if (opened) openSide(opened);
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
	if (closing || reading !== null) return;
	point(null);
	// A key shows the rest of the output at once, and then acts.
	hurry?.();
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
		wipe();
		writePrompt();
		row = 0;
		return render();
	}
	if (key === "\x12" || key === "\x1b[A") return openSearch();
	if (!line && (key === "`" || key === "\x1b")) return leave();
	if (key.startsWith("\x1b")) return;
	const text = key.replace(/[\x00-\x1f]/g, " ");
	set(before() + text + after(), at + text.length);
}

function follow(uri: string, event: MouseEvent) {
	const [kind, ...rest] = uri.split(":");
	const value = rest.join(":");
	if (kind === "page") location.hash = value;
	else if (search || closing) return;
	else if (kind === "run") submit(value);
	// A directory: `⌘` opens the editor, and a plain click also goes in.
	else if (kind === "dir") {
		if (event.metaKey || event.ctrlKey) return submit(`cat ${value}`);
		submit(`cd ${value}`);
		if (dock()) openSide(value);
	}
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
	size = (CELL_WIDTH * 100) / pen.measureText("M").width;
	host.style.setProperty("--term-size", `${size * zoom()}px`);
	const next = new Terminal({
		allowTransparency: true,
		allowProposedApi: true,
		cursorStyle: "bar",
		cursorWidth: 2,
		cursorInactiveStyle: "bar",
		fontFamily: `${FONT}, monospace`,
		fontSize: size * zoom(),
		lineHeight: 1,
		scrollback: 5000,
		theme: theme(),
		linkHandler: {
			activate: (event, uri) => follow(uri, event),
			hover: (event, uri) => {
				if (uri.startsWith("dir:")) point({ path: uri.slice(4), x: event.clientX, y: event.clientY });
			},
			leave: () => point(null),
			allowNonHttpProtocols: true,
		},
	});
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
	addEventListener("zoomchange", () => {
		next.options.fontSize = size * zoom();
		host.style.setProperty("--term-size", `${size * zoom()}px`);
		requestAnimationFrame(refit);
	});
	next.onScroll(() => point(null));
	term = next;
	refit();
	// The WebGL part sets the size of its canvas once more, from device pixels, in
	// the same frame. This observer is newer than that one, so it draws after it.
	const canvas = host.querySelector(".xterm-screen canvas:not([class])");
	if (canvas) new ResizeObserver(paint).observe(canvas);
	trail(next, host.querySelector<HTMLElement>(".xterm-screen")!);
	next.onData(input);
	new ResizeObserver(() => {
		if (!host.isConnected || !host.clientHeight) return;
		refit();
		term!.scrollToBottom();
		row = Math.floor((2 + at) / next.cols);
		if (search) write(draw(search, next.cols, next.rows));
	}).observe(host);
	ask();
	next.focus();
}

let starting: Promise<void> | undefined;

type Mount = {
	model: Model;
	onExit: () => void;
	onState: (state: State) => void;
	/** Whether there is room for the editor beside the terminal. */
	dock: () => boolean;
};

/** Puts the terminal in `box`. The first call makes it. */
export async function mount(box: HTMLElement, options: Mount) {
	({ model, onExit, onState, dock } = options);
	if (!dock()) side = null;
	cwd ||= root(model);
	box.append(host);
	await (starting ??= start());
	refit();
	toEnd();
	if (reading === null) term!.focus();
	tell();
}

/** Goes to a directory, as `cd` does, without a line on the screen. */
export function moveTo(path: string) {
	if (path === cwd) return;
	cwd = path;
	if (!term || reading !== null || search) return;
	hurry?.();
	write(`${row ? `\x1b[${row}A` : ""}\x1b[1A\r\x1b[J`);
	clocks.pop()?.dispose();
	writePrompt();
	row = 0;
	render();
}
