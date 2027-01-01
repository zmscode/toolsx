// What the UI shows: each public declaration with its public path.

import * as zig from "./zig";

export type Entry = {
	path: string;
	name: string;
	index: number;
	category: number;
	kind: zig.Kind;
	summary: string;
	tags: string[];
};

export type Model = {
	entries: Entry[];
	byPath: Map<string, Entry>;
	byIndex: Map<number, Entry>;
	children: Map<string, Entry[]>;
};

export const TAG_LINE = /^#[A-Za-z][\w-]*(\s+#[A-Za-z][\w-]*)*$/;
// The categories of Zig that have public names in them.
const WITH_MEMBERS = [0, 1, 10];
const INDEXED_MAX = 5000;

export const parse = (html: string) => new DOMParser().parseFromString(html, "text/html").body;

function comment(index: number) {
	const lines = [...parse(zig.docs(index)).querySelectorAll("p")].map((p) =>
		p.textContent!.trim(),
	);
	const tags = lines
		.filter((line) => TAG_LINE.test(line))
		.flatMap((line) => line.split(/\s+/).map((tag) => tag.slice(1).toLowerCase()));
	const first = lines.find((line) => !TAG_LINE.test(line)) ?? "";
	return { tags, summary: first.replace(/\s+/g, " ").split(/(?<=\.) /)[0] };
}

export function entry(path: string, name: string, start: number): Entry {
	const { index, category } = zig.resolve(start);
	return { path, name, index, category, kind: zig.kindOf(category), ...comment(index) };
}

/** Breadth first, so a declaration with two names gets the short one. */
export function buildModel(): Model {
	// `build_options` is a module that the build makes, with no documentation.
	const [project, ...others] = zig
		.roots()
		.filter(({ name }) => name !== "build_options")
		.map(({ name, index }) => entry(name, name, index));
	const queue = [project];
	const entries = [project];
	const children = new Map<string, Entry[]>();
	const seen = new Set([project.index]);
	for (let at = 0; entries.length < INDEXED_MAX; at += 1) {
		// A dependency that the project exports is already under its public name.
		while (at === queue.length && others.length > 0) {
			const other = others.shift()!;
			if (seen.has(other.index)) continue;
			seen.add(other.index);
			queue.push(other);
			entries.push(other);
		}
		if (at === queue.length) break;
		const parent = queue[at];
		const found = zig
			.members(parent.index, parent.category)
			.map((member) => {
				const name = zig.name(member);
				return entry(`${parent.path}.${name}`, name, member);
			})
			.sort((a, b) => a.name.localeCompare(b.name));
		children.set(parent.path, found);
		for (const item of found) {
			entries.push(item);
			if (!WITH_MEMBERS.includes(item.category) || seen.has(item.index)) continue;
			seen.add(item.index);
			if (!zig.fqn(item.index).startsWith("std.")) queue.push(item);
		}
	}
	const byPath = new Map(entries.map((item) => [item.path, item]));
	const byIndex = new Map<number, Entry>();
	for (const item of entries) if (!byIndex.has(item.index)) byIndex.set(item.index, item);
	return { entries, byPath, byIndex, children };
}

// How well a word matches. A higher number is better, and 0 is no match.
function score(word: string, item: Entry): number {
	const path = item.path.toLowerCase();
	const name = item.name.toLowerCase();
	if (name === word) return 100;
	if (name.startsWith(word)) return 80;
	if (name.includes(word)) return 60;
	if (path.includes(word)) return 40;
	if (item.tags.some((tag) => tag.startsWith(word))) return 30;
	if (item.summary.toLowerCase().includes(word)) return 20;
	let from = 0;
	for (const letter of word) {
		from = path.indexOf(letter, from) + 1;
		if (from === 0) return 0;
	}
	return 10;
}

export function search(model: Model, query: string): Entry[] {
	const words = query.toLowerCase().split(/\s+/).filter(Boolean);
	const tags = words.filter((word) => word.startsWith("#")).map((word) => word.slice(1));
	const plain = words.filter((word) => !word.startsWith("#"));
	const results: [number, Entry][] = [];
	for (const item of model.entries) {
		if (!tags.every((tag) => item.tags.some((have) => have.startsWith(tag)))) continue;
		const scores = plain.map((word) => score(word, item));
		if (!scores.includes(0)) results.push([scores.reduce((a, b) => a + b, 0), item]);
	}
	const depth = (item: Entry) => item.path.split(".").length;
	results.sort(
		(a, b) => b[0] - a[0] || depth(a[1]) - depth(b[1]) || a[1].path.localeCompare(b[1].path),
	);
	return results.slice(0, 50).map(([, item]) => item);
}
