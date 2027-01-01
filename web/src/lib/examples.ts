// The code that shows how to use a page and its members, with the text that
// explains it.

import { type Description, describe } from "./describe";
import type { Entry, Model } from "./model";
import { parse } from "./model";

export type Example = { item: Entry; of: Description };

const hasCode = (html: string) =>
	[...parse(html).querySelectorAll("pre code")].some(
		(code) => !/language-(?!zig)/.test(code.className),
	);

/** The members that have code, and those that do not yet. */
export function examples(model: Model, items: Entry[]) {
	const found: Example[] = [];
	const without: Entry[] = [];
	for (const item of items) {
		if (item.kind === "module") continue;
		const of = describe(item.index, model, item.path);
		if (of.example || hasCode(of.docs)) found.push({ item, of });
		else if (item.kind !== "errors") without.push(item);
	}
	return { found, without };
}

/** The "Example" part of the overview of a module: one realistic task. */
export const task = (overview: string) => part(overview, "Example");

/** The part of an overview under `## <title>`. */
export function part(overview: string, title: string): string {
	const sections = overview.split(/^(?=## )/m);
	return sections.find((section) => section.split("\n", 1)[0].trim() === `## ${title}`) ?? "";
}
