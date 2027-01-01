// The members of a page: modules and types as links, and the others in full.

import { useMemo } from "react";
import { Body } from "../../components/Body";
import { FileLink } from "../../components/FileLink";
import { Heading } from "../../components/Heading";
import { KindIcon } from "../../components/KindIcon";
import { Rows } from "../../components/Rows";
import { describe } from "../../lib/describe";
import { GROUPS, isInline } from "../../lib/groups";
import type { Entry, Model } from "../../lib/model";

function Member({ model, item }: { model: Model; item: Entry }) {
	const of = useMemo(() => describe(item.index, model, item.path), [model, item]);
	return (
		<article className="card">
			<div className="card-head">
				<KindIcon kind={item.kind} className="size-4.5" />
				<h3
					id={item.path}
					data-kind={item.kind}
					className="scroll-mt-20 break-all font-mono text-base font-bold"
					translate="no"
				>
					<a href={`#${item.path}`}>{item.name}</a>
				</h3>
				<FileLink file={of.file} line={of.line} />
			</div>
			<div className="p-3.5">
				<Body of={of} />
			</div>
		</article>
	);
}

export function Reference({ model, members }: { model: Model; members: Entry[] }) {
	return GROUPS.map(([label, kind]) => {
		const found = members.filter((member) => member.kind === kind);
		if (found.length === 0) return null;
		return (
			<section key={kind}>
				<Heading kind={kind} count={found.length}>
					{label}
				</Heading>
				{found.every(isInline) ? (
					<div className="space-y-3">
						{found.map((member) => (
							<Member key={member.path} model={model} item={member} />
						))}
					</div>
				) : (
					<Rows items={found} />
				)}
			</section>
		);
	});
}
