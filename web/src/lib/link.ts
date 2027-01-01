// Makes the names in code into links, for each name that has a page.

import { type Model, parse } from "./model";
import * as zig from "./zig";

const CHAIN = /(?<![\w@])[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*/g;
const SKIP = "a, .tok-str, .tok-comment";

/**
 * The declaration that `path` names: a member of `scope`, of the module around
 * it, or a full path. A short name does not reach the top of the package, because
 * `Io` in a signature is most often `std.Io`, not a module with that name.
 */
function lookup(model: Model, scope: string, path: string) {
	for (let at = scope; ; at = at.slice(0, at.lastIndexOf("."))) {
		const found = model.byPath.get(`${at}.${path}`);
		if (found) return found;
		if (at.split(".").length <= 2) return model.byPath.get(path);
	}
}

// The path that a chain in code names, up to its word `at`. A `std` name is not in
// the model, so Zig answers for it. Code often imports a module by its own name,
// such as `bench.run`, so a chain can also start at a module of the package.
function resolve(model: Model, scope: string, words: string[], at: number) {
	const path = words.slice(0, at + 1).join(".");
	if (words[0] === "std") return at > 0 && zig.find(path) !== null ? path : undefined;
	const found = lookup(model, scope, path);
	if (found || words.length === 1) return found?.path;
	const root = scope.split(".")[0];
	const full = (end: number) => model.byPath.get(`${root}.${words.slice(0, end).join(".")}`);
	return full(2) ? full(at + 1)?.path : undefined;
}

// In a block of code, a single word is only a link when it is clearly a type or a
// call. A variable often has the name of a function, such as `run`.
function isUse(text: string, start: number, word: string) {
	const before = text.slice(0, start);
	const after = text.slice(start + word.length);
	if (before.endsWith(".") || /\b(const|var|fn)\s+$/.test(before) || after.startsWith(":"))
		return false;
	return /^[A-Z]/.test(word) || after.startsWith("(");
}

type Range = { start: number; end: number; path: string };

// `inline` is a name in a sentence, which is always meant as a name.
function ranges(model: Model, scope: string, text: string, inline: boolean): Range[] {
	const found: Range[] = [];
	for (const match of text.matchAll(CHAIN)) {
		const words = match[0].split(".");
		if (words.length === 1 && !inline && !isUse(text, match.index, words[0])) continue;
		let start = match.index;
		for (let at = 0; at < words.length; at += 1) {
			const path = resolve(model, scope, words, at);
			// `std` itself has no card, but what is in it does.
			if (!path && !(words[0] === "std" && at === 0)) break;
			if (path && path !== scope) found.push({ start, end: start + words[at].length, path });
			start += words[at].length + 1;
		}
	}
	return found;
}

/** Puts a link around the characters of one range, which are in one text node. */
function wrap(block: Element, { start, end, path }: Range) {
	const walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT);
	let from = 0;
	while (walker.nextNode()) {
		const node = walker.currentNode as Text;
		const to = from + node.length;
		if (start >= from && end <= to) {
			if (node.parentElement!.closest(SKIP)) return;
			const part = node.splitText(start - from);
			part.splitText(end - start);
			const link = document.createElement("a");
			link.href = `#${path}`;
			link.className = "ref";
			part.replaceWith(link);
			link.append(part);
			return;
		}
		from = to;
	}
}

/**
 * `html` with links in its code. With `whole`, all of `html` is code. Without it,
 * only its `code` and `pre` elements are.
 */
export function link(html: string, model: Model, scope: string, whole = false): string {
	if (!html) return html;
	const body = parse(html);
	const blocks = whole ? [body] : [...body.querySelectorAll("pre, :not(pre) > code")];
	for (const block of blocks) {
		const inline = !whole && block.tagName === "CODE" && !block.closest("pre");
		// From the end, so that each range before it keeps its place.
		for (const range of ranges(model, scope, block.textContent!, inline).reverse())
			wrap(block, range);
	}
	return body.innerHTML;
}
