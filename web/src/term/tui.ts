// The docs as a program of the terminal: the `.md` files of the modules at the
// left, and at the right the selected one, or the docs of a name that a link in it
// leads to. Keys and the mouse move in it.

import { marks, toggleMark, visit } from "../lib/marks";
import { type Entry, type Model, search } from "../lib/model";
import * as a from "./ansi";
import { CODE, type View, render, views } from "./pages";
import { root } from "./shell";

const FILE = "\u{e8ef}";
// The round ends of a tab, as the prompt has.
const LEFT = "\u{e0b6}";
const RIGHT = "\u{e0b4}";
/** The rows of the tabs and of the line below them. */
const TABS = 2;

type Place = { selected: string; view: number; scroll: number };
type Spot = { line: number; start: number; end: number; path: string };
type Page = { key: string; lines: string[]; spots: Spot[] };

export type Tui = Place & {
	model: Model;
	focus: "tree" | "page";
	/** The text of the filter, while the reader types one. */
	filter: string | null;
	/** Only the names with a mark are in the browser. */
	marked: boolean;
	/** The text to find in the page, while the reader types or looks for it. */
	find: { text: string; typing: boolean } | null;
	/** The link that the keys or the pointer are on. */
	spot: number;
	past: Place[];
	future: Place[];
	/** The `.md` files of the modules, as they arrive. */
	guides: Map<string, string>;
	/** A short message at the bottom, until the next key. */
	said: string;
	redraw: () => void;
	/** The page in lines, made once for each name, view and width. */
	page: Page;
	size: { columns: number; rows: number };
};

export type Result = "draw" | "quit" | { man: string };

export function tui(model: Model, path: string, redraw: () => void): Tui {
	const state: Tui = {
		model,
		selected: path,
		focus: "tree",
		view: 0,
		scroll: 0,
		filter: null,
		marked: false,
		find: null,
		spot: -1,
		past: [],
		future: [],
		guides: new Map(),
		said: "",
		redraw,
		page: { key: "", lines: [], spots: [] },
		size: { columns: 80, rows: 24 },
	};
	// The package has no `.md` file, so the first module is the first page.
	show(state, path === root(model) ? (files(state)[0]?.path ?? path) : path);
	return state;
}

/** Each module of the package has one file in the browser. */
const files = (state: Tui) => state.model.children.get(root(state.model)) ?? [];

/** The module that a name is in, which the browser shows as selected. */
const file = (path: string) => path.split(".").slice(0, 2).join(".");

const isFile = (state: Tui, item: Entry) => item.path === `${root(state.model)}.${item.name}`;

function guide(state: Tui, item: Entry) {
	if (!isFile(state, item)) return "";
	const found = state.guides.get(item.path);
	if (found !== undefined) return found;
	state.guides.set(item.path, "");
	void fetch(`/overview/${item.name}.md`).then(async (answer) => {
		if (!answer.ok) return;
		state.guides.set(item.path, await answer.text());
		state.redraw();
	});
	return "";
}

const current = (state: Tui) => state.model.byPath.get(state.selected)!;

/** Goes to a name. */
function show(state: Tui, path: string) {
	if (!state.model.byPath.has(path)) return;
	Object.assign(state, { selected: path, view: 0, scroll: 0, spot: -1, filter: null, find: null });
	visit(path);
}

const place = ({ selected, view, scroll }: Tui): Place => ({ selected, view, scroll });

/** Follows a link, so that the reader can come back. */
export function select(state: Tui, path: string) {
	if (!state.model.byPath.has(path) || path === state.selected) return;
	state.past.push(place(state));
	state.future = [];
	show(state, path);
}

function travel(state: Tui, from: Place[], to: Place[]) {
	const next = from.pop();
	if (!next) return;
	to.push(place(state));
	show(state, next.selected);
	Object.assign(state, { view: next.view, scroll: next.scroll });
}

/** The names in the browser. */
function list(state: Tui): Entry[] {
	const { model, filter } = state;
	if (state.marked) return marks().flatMap((path) => model.byPath.get(path) ?? []);
	const text = filter?.toLowerCase() ?? "";
	return files(state).filter((item) => item.name.toLowerCase().includes(text));
}

/** The name in the browser that goes with the page. */
const chosen = (state: Tui) => (state.marked ? state.selected : file(state.selected));

/** Breaks a line with colours at `size` cells, and keeps its colour and link. */
function chop(line: string, size: number) {
	const tokens = line.match(/\x1b\[[\d;]*m|\x1b\]8;;[^\x1b]*\x1b\\|[^]/gu) ?? [];
	const out: string[] = [];
	let row = "";
	let cells = 0;
	let style = "";
	let linked = "";
	for (const token of tokens) {
		if (token.startsWith("\x1b[")) style = token === "\x1b[0m" ? "" : style + token;
		else if (token.startsWith("\x1b]")) linked = token === "\x1b]8;;\x1b\\" ? "" : token;
		else if (cells === size) {
			out.push(`${row}\x1b[0m\x1b]8;;\x1b\\`);
			row = linked + style;
			cells = 0;
		}
		row += token;
		if (!token.startsWith("\x1b")) cells++;
	}
	out.push(`${row}\x1b[0m\x1b]8;;\x1b\\`);
	return out;
}

/** Where the links of the lines are, in cells. */
function spotsOf(lines: string[]) {
	const spots: Spot[] = [];
	lines.forEach((line, at) => {
		for (const found of line.matchAll(/\x1b\]8;;page:([^\x1b]+)\x1b\\(.*?)\x1b\]8;;\x1b\\/g)) {
			const start = a.width(line.slice(0, found.index));
			spots.push({ line: at, start, end: start + a.width(found[2]), path: found[1] });
		}
	});
	return spots;
}

function page(state: Tui, size: number) {
	const item = current(state);
	const text = guide(state, item);
	const view = views(state.model, item, text)[state.view] ?? "Source";
	const key = `${item.path} ${view} ${size} ${text.length}`;
	if (state.page.key === key) return state.page;
	// Prose is easy to read in a short line. Code keeps its own lines.
	const body = render(view, state.model, item, text, Math.min(size, 96));
	const lines = body.split("\n").flatMap((line) => chop(line, size));
	state.spot = -1;
	return (state.page = { key, lines, spots: spotsOf(lines) });
}

const sizes = ({ size, focus }: Tui) => {
	const narrow = size.columns < 70;
	const side = narrow
		? focus === "tree"
			? size.columns
			: 0
		: Math.min(44, Math.max(28, Math.floor(size.columns * 0.28)));
	const inner = Math.max(1, size.rows - 4);
	return { side, main: size.columns - side, inner, high: Math.max(1, inner - TABS) };
};

const firstOf = (state: Tui, items: Entry[], inner: number) => {
	const at = Math.max(0, items.findIndex((item) => item.path === chosen(state)));
	return Math.max(0, Math.min(at - Math.floor(inner / 2), items.length - inner));
};

/** The top edge of a box, with a title in it. */
function edge(width: number, title: string, focused: boolean) {
	const colour = focused ? a.yellow : a.grey;
	const room = Math.max(0, width - a.width(title) - 5);
	return `${colour("╭─")} ${title} ${colour(`${"─".repeat(room)}╮`)}`;
}

const foot = (width: number, focused: boolean) =>
	(focused ? a.yellow : a.grey)(`╰${"─".repeat(Math.max(0, width - 2))}╯`);

const side = (text: string, width: number, focused: boolean) => {
	const bar = (focused ? a.yellow : a.grey)("│");
	return `${bar} ${a.pad(text, width - 4)} ${bar}`;
};

function row(state: Tui, item: Entry | undefined, width: number) {
	if (!item) return "";
	const star = marks().includes(item.path) ? " ★" : "";
	const name = state.marked ? item.path : `${item.name}.md`;
	const label = a.cut(name, Math.max(4, width - 10));
	if (item.path === chosen(state))
		return `\x1b[7m${a.pad(` ${FILE} ${label}${star}`, width - 4)}\x1b[0m`;
	return ` ${a.yellow(FILE)} ${label}${a.yellow(star)}`;
}

const shownViews = (state: Tui) => views(state.model, current(state), guide(state, current(state)));

/** Each tab, with the cells that it takes. */
function tabsOf(state: Tui) {
	let end = 0;
	return shownViews(state).map((view: View, index) => {
		const label = `${index + 1} ${view}`;
		const start = end;
		end += label.length + 5;
		return { label, start, end: end - 1 };
	});
}

/** The tabs of the page, and the line below them that marks the open one. */
function tabs(state: Tui, width: number) {
	const all = tabsOf(state);
	const names = all.map(({ label }, index) =>
		index === state.view
			? `\x1b[38;5;16m${LEFT}\x1b[48;5;16m\x1b[38;5;22m\x1b[1m ${label} \x1b[0m\x1b[38;5;16m${RIGHT}\x1b[0m`
			: a.grey(`  ${label}  `),
	);
	const { start, end } = all[state.view] ?? { start: 0, end: 0 };
	const rule = `${a.grey("─".repeat(start))}${a.yellow("━".repeat(end - start))}${a.grey("─".repeat(Math.max(0, width - end)))}`;
	return [names.join(" "), rule];
}

/** A line of the page, with the link of the keys and the found text reversed. */
function marked(state: Tui, at: number) {
	let line = state.page.lines[at] ?? "";
	const spot = state.page.spots[state.spot];
	if (spot?.line === at) {
		const open = `\x1b]8;;page:${spot.path}\x1b\\`;
		line = line.replace(new RegExp(`${RegExp.escape(open)}(.*?)\x1b\\]8;;`), (_, text) => `${open}\x1b[7m${text}\x1b[27m\x1b]8;;`);
	}
	const text = state.find?.text;
	if (text) {
		const found = new RegExp(`(\x1b\\[[\\d;]*m|\x1b\\]8;;[^\x1b]*\x1b\\\\)|${RegExp.escape(text)}`, "gi");
		line = line.replace(found, (all, hidden) => hidden ?? `\x1b[7m${all}\x1b[27m`);
	}
	return line;
}

/** The bottom line: what the link is, a message, or the keys. */
function status(state: Tui, columns: number) {
	const spot = state.page.spots[state.spot];
	const item = spot && state.model.byPath.get(spot.path);
	if (item) return `${a.yellow("→")} ${a.bold(item.path)}  ${a.grey(a.cut(item.summary, columns - item.path.length - 6))}`;
	if (state.said) return a.green(state.said);
	if (state.find?.typing) return `${a.bold(a.yellow("find"))} ${state.find.text}▏`;
	const keys: [string, string][] =
		state.focus === "tree"
			? [["↑↓", "file"], ["→", "read"], ["/", "filter"], ["M", "marks"]]
			: [["↑↓", "scroll"], ["tab", "link"], ["enter", "follow"], ["⌫", "back"], ["?", "find"], ["y", "copy"]];
	keys.push(["1-4", "view"], ["m", "mark"], ["o", "web page"], ["q", "quit"]);
	const bar = keys.map(([key, about]) => `${a.bold(a.yellow(key))} ${a.grey(about)}`);
	// Keys that do not fit are left out, and the last one always shows.
	while (a.width(bar.join("   ")) > columns - 2 && bar.length > 1) bar.splice(-2, 1);
	return bar.join("   ");
}

export function draw(state: Tui) {
	const { columns, rows } = state.size;
	const { side: wide, main, inner, high } = sizes(state);
	const items = list(state);
	const first = firstOf(state, items, inner);
	const text = main ? page(state, main - 4).lines : [];
	state.scroll = Math.max(0, Math.min(state.scroll, text.length - high));

	const item = current(state);
	const name = `\x1b[48;5;16m\x1b[38;5;22m\x1b[1m ${root(state.model)} docs \x1b[0m`;
	const star = marks().includes(item.path) ? a.yellow(" ★") : "";
	const head = `${name} ${a.grey(item.path.replaceAll(".", " › "))}${star}`;
	const more = text.length > high ? a.grey(`${state.scroll + 1}/${text.length}`) : "";
	const title = isFile(state, item) && state.view === 0 ? `${item.name}.md` : item.name;
	const browser =
		state.filter !== null
			? `/${state.filter}▏`
			: a.bold(state.marked ? "Marks" : `${root(state.model)}/`);
	const focused = state.focus === "page";
	const bar = main ? tabs(state, main - 4) : [];

	const out = [
		head,
		(wide ? edge(wide, browser, !focused) : "") +
			(main ? edge(main, `${a.bold(title)} ${more}`, focused) : ""),
	];
	for (let at = 0; at < inner; at++) {
		let line = "";
		if (wide) line += side(row(state, items[first + at], wide), wide, !focused);
		if (main) line += side(bar[at] ?? marked(state, state.scroll + at - TABS), main, focused);
		out.push(line);
	}
	out.push((wide ? foot(wide, !focused) : "") + (main ? foot(main, focused) : ""));
	out.push(` ${status(state, columns)}`);
	const screen = out.map((line, at) => `\x1b[${at + 1};1H\x1b[2K${line}`).join("");
	return `\x1b[?2026h${screen}\x1b[${rows};${columns}H\x1b[?2026l`;
}

/** Shows another file of the browser. */
function browse(state: Tui, path: string) {
	if (path !== state.selected)
		Object.assign(state, { selected: path, view: 0, scroll: 0, spot: -1 });
}

function move(state: Tui, step: number) {
	if (state.focus === "page") {
		state.scroll += step;
		state.spot = -1;
		return;
	}
	const items = list(state);
	const at = items.findIndex((item) => item.path === chosen(state));
	const next = items[Math.max(0, Math.min(items.length - 1, at + step))];
	if (next) browse(state, next.path);
}

/** Goes from the browser to the page. */
function enter(state: Tui) {
	if (state.filter !== null) show(state, state.selected);
	state.focus = "page";
	visit(state.selected);
}

/** Moves to the next link of the page, and scrolls to it. */
function cycle(state: Tui, step: number) {
	const { spots } = state.page;
	if (!spots.length) return;
	const { high } = sizes(state);
	const seen = (at: number) => spots[at].line >= state.scroll && spots[at].line < state.scroll + high;
	let next = (state.spot + step + spots.length) % spots.length;
	// The first one is the first on the screen.
	if (state.spot < 0) next = Math.max(0, spots.findIndex((_, at) => seen(at)));
	state.spot = next;
	if (!seen(next)) state.scroll = spots[next].line - (high >> 1);
}

/** Goes to the next line, after the top one, that has the text to find. */
function seek(state: Tui) {
	const text = state.find?.text.toLowerCase();
	if (!text) return;
	const has = (line: string) => line.replace(/\x1b\[[\d;]*m|\x1b\]8;;[^\x1b]*\x1b\\/g, "").toLowerCase().includes(text);
	const { lines } = state.page;
	for (let step = 1; step <= lines.length; step++) {
		const at = (state.scroll + step) % lines.length;
		if (!has(lines[at])) continue;
		state.scroll = at;
		return;
	}
	state.said = `${state.find!.text}: not in this page`;
}

/** Copies the first block of code on the screen. */
function copy(state: Tui) {
	const { high } = sizes(state);
	const bare = state.page.lines.map((line) => line.replace(/\x1b\[[\d;]*m|\x1b\]8;;[^\x1b]*\x1b\\/g, ""));
	const code = (at: number) => bare[at]?.startsWith(CODE);
	let from = state.scroll;
	while (from < state.scroll + high && !code(from)) from++;
	if (!code(from)) return void (state.said = "no code on the screen");
	while (code(from - 1)) from--;
	let to = from;
	while (code(to) || (bare[to] === "" && code(to + 1))) to++;
	void navigator.clipboard.writeText(bare.slice(from, to).map((line) => line.slice(CODE.length)).join("\n"));
	state.said = `copied ${to - from} lines`;
}

function mouse(state: Tui, button: number, x: number, y: number) {
	const { side: wide, inner } = sizes(state);
	const over = x <= wide ? "tree" : "page";
	// The cell in the page, and its row on the screen below the top edge.
	const column = x - wide - 3;
	const at = y - 3;
	const line = at - TABS + state.scroll;
	const spot =
		over === "page" && at >= TABS && at < inner
			? state.page.spots.findIndex((each) => each.line === line && column >= each.start && column < each.end)
			: -1;
	// The pointer moves with no button down.
	if (button === 35) {
		if (spot === state.spot) return false;
		state.spot = spot;
		return true;
	}
	if (button === 64 || button === 65) {
		state.focus = over;
		move(state, button === 64 ? -3 : 3);
		return true;
	}
	if (button !== 0) return false;
	state.focus = over;
	if (spot >= 0) select(state, state.page.spots[spot].path);
	else if (over === "page" && at === 0) {
		const tab = tabsOf(state).findIndex(({ start, end }) => column >= start && column < end);
		if (tab >= 0) Object.assign(state, { view: tab, scroll: 0, spot: -1 });
	} else if (over === "tree" && at >= 0 && at < inner) {
		const items = list(state);
		const found = items[firstOf(state, items, inner) + at];
		if (!found) return true;
		show(state, found.path);
		// A narrow screen shows one pane, so a click goes on to the page.
		state.focus = state.size.columns < 70 ? "page" : "tree";
	}
	return true;
}

export function key(state: Tui, data: string): Result | "none" {
	const clicked = [...data.matchAll(/\x1b\[<(\d+);(\d+);(\d+)([Mm])/g)];
	if (clicked.length) {
		let changed = false;
		for (const [, button, x, y, kind] of clicked)
			if (kind === "M") changed = mouse(state, Number(button), Number(x), Number(y)) || changed;
		return changed ? "draw" : "none";
	}
	const { inner } = sizes(state);
	const reading = state.focus === "page";
	state.said = "";
	if (data === "\x03") return "quit";
	if (data === "\x1b[A") move(state, -1);
	else if (data === "\x1b[B") move(state, 1);
	else if (data === "\x1b[5~") move(state, -inner);
	else if (data === "\x1b[6~") move(state, inner);
	else if (state.find?.typing) {
		if (data === "\x1b") state.find = null;
		else if (data === "\r") {
			state.find.typing = false;
			seek(state);
		} else if (data === "\x7f") state.find.text = state.find.text.slice(0, -1);
		else if (data >= " ") state.find.text += data;
	} else if (state.filter !== null) {
		if (data === "\x1b") state.filter = null;
		else if (data === "\r") enter(state);
		else if (data === "\x7f") state.filter = state.filter.slice(0, -1);
		else if (data >= " ") state.filter += data;
		const items = list(state);
		if (state.filter && !items.some((item) => item.path === chosen(state)))
			browse(state, items[0]?.path ?? state.selected);
	} else if (data === "q") return "quit";
	else if (data === "\x1b") {
		if (state.find) state.find = null;
		else if (reading) state.focus = "tree";
		else return "quit";
	} else if (data === "o") return { man: state.selected };
	else if (data === "k") move(state, -1);
	else if (data === "j") move(state, 1);
	else if (data === "d" || data === " ") move(state, inner >> 1);
	else if (data === "u" || data === "b") move(state, -(inner >> 1));
	else if (data === "g") move(state, -1e6);
	else if (data === "G") move(state, 1e6);
	else if (data === "\t" || data === "n" || data === "\x1b[Z" || data === "p") {
		if (data === "n" && state.find) seek(state);
		else if (!reading) state.focus = "page";
		else cycle(state, data === "\t" || data === "n" ? 1 : -1);
	} else if (data >= "1" && data <= "4") {
		if (Number(data) <= shownViews(state).length)
			Object.assign(state, { view: Number(data) - 1, scroll: 0 });
	} else if (data === "/") Object.assign(state, { filter: "", focus: "tree" });
	else if (data === "?") Object.assign(state, { find: { text: "", typing: true }, focus: "page" });
	else if (data === "y") copy(state);
	else if (data === "m") state.said = toggleMark(state.selected) ? "marked" : "mark removed";
	else if (data === "M") Object.assign(state, { marked: !state.marked, focus: "tree" });
	else if (data === "[" || data === "\x7f") travel(state, state.past, state.future);
	else if (data === "]") travel(state, state.future, state.past);
	else if (data === "\r") {
		const spot = state.page.spots[state.spot];
		if (!reading) enter(state);
		else if (spot) select(state, spot.path);
	} else if (data === "\x1b[C" || data === "l") {
		if (!reading) enter(state);
	} else if (data === "\x1b[D" || data === "h") {
		// Back through the links, then to the browser.
		if (!reading) return "none";
		if (state.past.length) travel(state, state.past, state.future);
		else state.focus = "tree";
	}
	return "draw";
}
