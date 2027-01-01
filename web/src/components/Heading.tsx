// The title of a group on a page.

import { type IconKind, KindIcon } from "./KindIcon";

export function Heading({
	children,
	kind,
	count,
}: {
	children: string;
	kind?: IconKind;
	count?: number;
}) {
	return (
		<h2 className="heading" data-count={count}>
			{kind && <KindIcon kind={kind} className="size-5" />}
			{children}
			{count !== undefined && (
				<span className="count" aria-hidden>
					{count}
				</span>
			)}
		</h2>
	);
}
