// The kinds of members, in the order that a page shows them.

import type { Entry } from "./model";

export const GROUPS = [
	["Modules", "module"],
	["Types", "type"],
	["Functions", "function"],
	["Error sets", "errors"],
	["Constants", "constant"],
] as const;

/** Functions, constants and error sets show on the page of their parent. */
export const isInline = (item: Entry) => item.kind !== "module" && item.kind !== "type";
