// All that a page shows about one declaration.

import { link } from "./link";
import { type Model, TAG_LINE, parse } from "./model";
import { signatureHtml } from "./signature";
import { colourCode } from "./highlight";
import * as zig from "./zig";

export type Failure = { name: string; cause: string };

/** An error of Zig: its name is the first element, and its text is after it. */
function failure(html: string): Failure {
	const body = parse(html);
	const first = body.firstElementChild;
	const name = first?.textContent?.trim().replace(/^error\./, "") ?? "";
	first?.remove();
	return { name, cause: body.innerHTML.replace(/^\s*:\s*/, "").trim() };
}

/** An item of an "Errors:" list. Without `error.Name` at its start, it is a note. */
function listed(item: Element): Failure {
	const first = item.firstElementChild ?? undefined;
	const named =
		first?.textContent?.startsWith("error.") && item.textContent!.trim().startsWith("error.");
	return named ? failure(item.innerHTML) : { name: "", cause: item.innerHTML.trim() };
}

/**
 * The doc comment without its tag lines, which show as buttons. Its "Errors:"
 * list takes the place of the errors of Zig, when it has each of their names.
 */
function prose(html: string, errors: string[]) {
	const body = parse(html);
	for (const p of body.querySelectorAll("p"))
		if (TAG_LINE.test(p.textContent!.trim())) p.remove();
	const title = [...body.querySelectorAll(":scope > p")].find((p) => p.textContent === "Errors:");
	const list = title?.nextElementSibling;
	const found = errors.map(failure);
	const replaces =
		list?.tagName === "UL" && found.every(({ name }) => list.textContent!.includes(name));
	if (!title || !replaces) return { docs: colourCode(body), failures: found };
	title.remove();
	list.remove();
	return { docs: colourCode(body), failures: [...list.children].map(listed) };
}

/** `path` is the scope of the names in the code of the declaration. */
export function describe(start: number, model: Model, path: string) {
	const { index, category } = zig.resolve(start);
	const lines = zig.lineNumbers(index);
	const text = prose(zig.docs(index), zig.errors(index, category));
	const code = (html: string) => link(html, model, path, true);
	const mixed = (html: string) => link(html, model, path);
	return {
		index,
		category,
		kind: zig.kindOf(category),
		file: zig.file(index),
		line: parse(lines).textContent?.match(/\d+/)?.[0],
		lines,
		signature: category === 3 ? code(signatureHtml(zig.signature(index))) : "",
		// Only a parameter with its own comment says more than the signature.
		params: zig
			.params(index, category)
			.filter((html) => html.includes("<p>"))
			.map(mixed),
		fields: category === 1 || category === 10 ? zig.fields(index).map(mixed) : [],
		example: code(zig.example(index)),
		source: zig.source(index),
		docs: mixed(text.docs),
		failures: text.failures.map(({ name, cause }) => ({ name, cause: mixed(cause) })),
	};
}

export type Description = ReturnType<typeof describe>;
