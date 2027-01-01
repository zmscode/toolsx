import type { Entry } from "../lib/model";
import { KindIcon } from "./KindIcon";

export function Rows({ items, full = false }: { items: Entry[]; full?: boolean }) {
	return (
		<div className="pair-box">
			{items.map((item) => (
				<a key={item.path} href={`#${item.path}`} className="pair-row group/row">
					<span className="key-cell flex items-center gap-2 group-hover/row:text-accent">
						<KindIcon kind={item.kind} name={item.name} />
						<span className="min-w-0 break-all font-mono text-[13px] font-semibold">
							{full ? item.path : item.name}
						</span>
					</span>
					<span className="truncate px-3.5 py-2 text-[13px] text-muted group-hover/row:bg-hover">
						{item.summary}
					</span>
				</a>
			))}
		</div>
	);
}
