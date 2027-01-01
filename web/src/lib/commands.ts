// The commands of the `:` line.

import { marks, toggleMark } from "./marks";
import { type Model, search } from "./model";
import { quit } from "./quit";
import { THEMES, saveTheme } from "./themes";

export type Context = {
	model: Model;
	/** The page now, or "" for the first page. */
	path: string;
	search: (query: string) => void;
	source: () => void;
	help: () => void;
	terminal: () => void;
};

const go = (path: string) => void (location.hash = path);

type Command = {
	about: string;
	/** The words that `Tab` can put after the command. */
	words?: (context: Context) => string[];
	/** Returns a message for the status line, if the command has one. */
	run: (context: Context, argument: string) => string | void;
};

const names = ({ model }: Context) => model.entries.map((item) => item.path);

export const COMMANDS: Record<string, Command> = {
	man: {
		about: "Open the page of a name.",
		words: names,
		run({ model }, name) {
			const found = model.byPath.get(name) ?? search(model, name)[0];
			if (!found) return `No manual entry for ${name}`;
			go(found.path);
		},
	},
	apropos: { about: "Search names and summaries.", run: (context, word) => context.search(word) },
	theme: {
		about: "Change the colours.",
		words: () => THEMES,
		run(_, name) {
			if (!THEMES.includes(name)) return `Themes: ${THEMES.join(" ")}`;
			saveTheme(name);
		},
	},
	index: { about: "List each name, from A to Z.", run: () => go("~index") },
	mark: {
		about: "Mark this page, or remove its mark.",
		run: ({ path }) =>
			path ? (toggleMark(path) ? `Marked ${path}` : `Removed the mark of ${path}`) : undefined,
	},
	marks: { about: `List the marked pages.`, run: () => go("~marks") },
	history: { about: "List the pages that you opened.", run: () => go("~history") },
	random: {
		about: "Open one page by chance.",
		run({ model }) {
			go(model.entries[Math.floor(Math.random() * model.entries.length)].path);
		},
	},
	src: { about: "Show the source file.", run: (context) => context.source() },
	help: { about: "Show the keys and the commands.", run: (context) => context.help() },
	sh: { about: "Open or close the terminal.", run: (context) => context.terminal() },
	q: { about: "Go back.", run: () => history.back() },
	quit: { about: "Stop the server.", run: () => void quit() },
};

export function run(context: Context, line: string): string | void {
	const [name, ...rest] = line.trim().split(/\s+/);
	if (!name) return;
	// A number is a line, as in `less`.
	if (/^\d+$/.test(name)) return scrollTo({ top: (Number(name) - 1) * 24 });
	if (!Object.hasOwn(COMMANDS, name)) return `Not a command: ${name}. Type :help`;
	return COMMANDS[name].run(context, rest.join(" "));
}

/** What `Tab` makes of the line, and the other choices. */
export function complete(context: Context, line: string) {
	const [name, ...rest] = line.split(" ");
	const argument = rest.join(" ");
	const words = rest.length ? (COMMANDS[name]?.words?.(context) ?? []) : Object.keys(COMMANDS);
	const start = rest.length ? argument : name;
	const found = words.filter(
		(word) => word.startsWith(start) || word.split(".").pop()!.startsWith(start),
	);
	if (found.length === 0) return { line, choices: [] };
	const head = rest.length ? `${name} ` : "";
	let same = found[0];
	for (const word of found) while (!word.startsWith(same)) same = same.slice(0, -1);
	const next = found.length === 1 ? found[0] : same.length > start.length ? same : start;
	return { line: head + next, choices: found.length > 1 ? found.slice(0, 12) : [] };
}

export const isMarked = (path: string) => marks().includes(path);
