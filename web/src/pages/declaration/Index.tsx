import { KindIcon } from "../../components/KindIcon";
import { GROUPS } from "../../lib/groups";
import type { Entry } from "../../lib/model";

// Each name on the page, at the top, to jump to.
export function Index({ members }: { members: Entry[] }) {
	return (
		<dl className="mt-4 grid overflow-hidden rounded-xl border border-line sm:grid-cols-[11rem_1fr]">
			{GROUPS.map(([label, kind]) => {
				const found = members.filter((member) => member.kind === kind);
				return found.length === 0 ? null : (
					<div key={kind} className="group/index contents">
						<dt className="key-cell flex items-start gap-1.5 border-t border-line text-[13px] font-semibold group-first/index:border-t-0">
							<KindIcon kind={kind} />
							{label}
							<span className="count ml-auto">{found.length}</span>
						</dt>
						<dd className="flex flex-wrap content-start gap-x-1.5 gap-y-1 border-t border-line px-3 py-2 font-mono text-[13px] group-first/index:border-t-0">
							{found.map((member) => (
								<a key={member.path} href={`#${member.path}`} className="index-link">
									{member.name}
								</a>
							))}
						</dd>
					</div>
				);
			})}
		</dl>
	);
}
