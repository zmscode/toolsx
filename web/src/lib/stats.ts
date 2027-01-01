// The numbers of a module or a type.

import type { Entry, Model } from "./model";
import * as zig from "./zig";

const NOUNS = [
	["module", "module"],
	["type", "type"],
	["function", "fn"],
	["errors", "error set"],
	["constant", "const"],
] as const;

export function stats(model: Model, item: Entry) {
	const members = model.children.get(item.path) ?? [];
	const counts = NOUNS.flatMap(([kind, noun]) => {
		const count = members.filter((member) => member.kind === kind).length;
		const plural = count === 1 || noun === "fn" ? noun : `${noun}s`;
		return count ? [`${count} ${plural}`] : [];
	});
	const files = new Set([item, ...members].map((each) => zig.file(each.index))).size;
	return { total: members.length, counts, files };
}
