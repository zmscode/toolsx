// How each kind of name looks, in the terminal and in the windows beside it.

import type { Entry, Model } from "./model";

export const FOLDER = "\u{f024b}";

/** The icon, the SGR code for the terminal, and the colour of the page. */
const LOOKS = {
	module: { icon: FOLDER, ansi: "34", css: "var(--type)" },
	type: { icon: "\u{eb5b}", ansi: "36", css: "var(--type)" },
	function: { icon: "\u{e8ef}", ansi: "33", css: "var(--accent)" },
	constant: { icon: "\u{eb5d}", ansi: "35", css: "var(--num)" },
	errors: { icon: "\u{f071}", ansi: "31", css: "var(--kw)" },
} as const;

/** A module or a type holds names, as a directory holds files. */
export const isDirectory = (model: Model, item: Entry) =>
	item.kind === "module" || item.kind === "type" || model.children.has(item.path);

export const look = (item: Entry) => LOOKS[item.kind];

export const members = (model: Model, item: Entry) => model.children.get(item.path) ?? [];

/** `stdx.fmt` shows as `~/stdx/fmt`. */
export const home = (path: string) => `~/${path.replaceAll(".", "/")}`;
