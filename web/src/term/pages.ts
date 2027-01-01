// What the TUI shows about a name: the guide of a module, which is its `.md` file,
// and the reference, examples and source that the web page of the name has.

import rehypeStringify from "rehype-stringify";
import remarkGfm from "remark-gfm";
import remarkParse from "remark-parse";
import remarkRehype from "remark-rehype";
import { unified } from "unified";
import { describe } from "../lib/describe";
import { examples, part, task } from "../lib/examples";
import { colourCode } from "../lib/highlight";
import { link } from "../lib/link";
import { type Entry, type Model, parse } from "../lib/model";
import * as a from "./ansi";

export type View = "Guide" | "Reference" | "Examples" | "Source";

const markdown = unified().use(remarkParse).use(remarkGfm).use(remarkRehype).use(rehypeStringify);

/** Code in a page starts with this, and `y` copies the lines that do. */
export const CODE = "    ";

/** A part of a `.md` file, with its names as links. */
function prose(model: Model, scope: string, text: string, size: number) {
	const html = colourCode(parse(String(markdown.processSync(text))));
	return a.comment(link(html, model, scope), size);
}

export function views(model: Model, item: Entry, guide: string): View[] {
	const own = (model.children.get(item.path) ?? []).length > 0 || item.kind !== "module";
	const all: View[] = own ? ["Reference", "Examples", "Source"] : ["Source"];
	return guide ? ["Guide", ...all] : all;
}

const heading = (text: string) => a.bold(a.yellow(text.toUpperCase()));
const named = (item: Entry, text = item.name) => a.link(a.cyan(text), `page:${item.path}`);
const plain = (html: string) => parse(html).textContent?.replace(/\s+/g, " ").trim() ?? "";

function reference(model: Model, item: Entry, guide: string, size: number) {
	const of = describe(item.index, model, item.path);
	const out: string[] = [];
	if (of.signature) out.push(heading("Synopsis"), a.code(of.signature, CODE));
	out.push(heading("Description"));
	out.push(of.docs ? a.comment(of.docs, size) : a.grey("No comment."));
	if (item.tags.length) out.push(item.tags.map((tag) => a.magenta(`#${tag}`)).join(" "));
	const table = (title: string, rows: string[]) => {
		if (rows.length) out.push(heading(title), ...rows.map((html) => a.comment(html, size)));
	};
	table("Parameters", of.params);
	table("Fields", of.fields);
	if (of.failures.length)
		out.push(
			heading("Errors"),
			of.failures
				.map(({ name, cause }) => `  ${a.red(name || "other errors")}  ${plain(cause)}`)
				.join("\n"),
		);
	if (of.example) out.push(heading("Example"), a.code(of.example, CODE));
	const defaults = part(guide, "Defaults");
	if (defaults) out.push(heading("Defaults"), prose(model, item.path, defaults.replace(/^## .*\n/, ""), size));
	const members = model.children.get(item.path) ?? [];
	if (members.length) {
		out.push(heading(`Contents (${members.length})`));
		const wide = Math.min(28, Math.max(...members.map((each) => each.name.length)) + 2);
		out.push(
			members
				.map((each) => `  ${a.pad(named(each), wide)} ${a.grey(a.cut(each.summary, size - wide - 3))}`)
				.join("\n"),
		);
	}
	const related = item.tags.length
		? model.entries.filter((each) => each !== item && each.tags.some((tag) => item.tags.includes(tag)))
		: [];
	if (related.length)
		out.push(heading("Related"), related.slice(0, 8).map((each) => `  ${named(each, each.path)}`).join("\n"));
	return out.join("\n\n");
}

function shown(model: Model, item: Entry, guide: string, size: number) {
	const own = describe(item.index, model, item.path);
	const out = [...parse(own.docs).querySelectorAll("pre")].map((block) => a.code(block.innerHTML, CODE));
	if (own.example) out.push(a.code(own.example, CODE));
	const whole = task(guide);
	if (whole) out.push(prose(model, item.path, whole, size));
	for (const { item: each, of } of examples(model, model.children.get(item.path) ?? []).found) {
		const blocks = [...parse(of.docs).querySelectorAll("pre")].map((block) => block.innerHTML);
		if (of.example) blocks.push(of.example);
		out.push(a.bold(named(each)), ...blocks.map((html) => a.code(html, CODE)));
	}
	return out.join("\n\n") || a.grey(`${item.name} has no example`);
}

export function render(view: View, model: Model, item: Entry, guide: string, size: number) {
	if (view === "Guide") return prose(model, item.path, guide, size);
	if (view === "Reference") return reference(model, item, guide, size);
	if (view === "Examples") return shown(model, item, guide, size);
	return a.code(describe(item.index, model, item.path).source, "");
}
