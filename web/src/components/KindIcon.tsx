// The mark of each kind of declaration, as a terminal shows it: one character
// and a colour. No two kinds share a mark.

import type { Kind } from "../lib/zig";

const KINDS = {
	module: ["/", "text-accent"],
	type: ["T", "text-type"],
	function: ["ƒ", "text-fn"],
	constant: ["#", "text-muted"],
	errors: ["!", "text-error"],
	// Not kinds of declaration, but parts of one.
	field: [".", "text-accent2"],
	parameter: ["@", "text-accent"],
} as const;

export type IconKind = Kind | "field" | "parameter";

type Props = { kind: IconKind; name?: string; className?: string };

export function KindIcon({ kind, className = "" }: Props) {
	const [mark, colour] = KINDS[kind];
	return (
		<span className={`kind ${colour} ${className.replace(/size-\S+/g, "")}`} aria-hidden>
			{mark}
		</span>
	);
}
