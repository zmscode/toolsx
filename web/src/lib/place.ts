// Which page shows an address.

import { isInline } from "./groups";
import type { Model } from "./model";
import * as zig from "./zig";

/** The path of the page that shows `path`, and the member to go to on it. */
export function place(model: Model, path: string) {
	// A link in a doc comment uses the name of the file, not the public name.
	const index = !path || path.startsWith("~") || model.byPath.has(path) ? null : zig.find(path);
	const known = index === null ? undefined : model.byIndex.get(zig.resolve(index).index);
	const full = known?.path ?? path;
	const item = model.byPath.get(full);
	const parent = full.slice(0, full.lastIndexOf("."));
	if (item && isInline(item) && model.byPath.has(parent)) return { page: parent, target: full };
	return { page: full, target: undefined };
}
