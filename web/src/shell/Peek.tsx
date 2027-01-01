// A type, beside the page that names it.

import { useMemo } from "react";
import { Code } from "../components/Code";
import { KindIcon } from "../components/KindIcon";
import { Members } from "../components/Members";
import { Rows } from "../components/Rows";
import { Sheet } from "../components/ui/sheet";
import { describe } from "../lib/describe";
import { isInline } from "../lib/groups";
import type { Entry, Model } from "../lib/model";

const button = "rounded-md p-1.5 text-muted hover:bg-hover hover:text-ink";

function Method({ model, item }: { model: Model; item: Entry }) {
	const of = useMemo(() => describe(item.index, model, item.path), [model, item]);
	return (
		<li className="py-3">
			<a
				href={`#${item.path}`}
				data-go
				className="flex items-center gap-2 font-mono text-sm font-semibold hover:text-accent"
			>
				<KindIcon kind={item.kind} />
				{item.name}
			</a>
			{item.summary && <p className="my-1.5 text-[13px] text-muted">{item.summary}</p>}
			{of.signature && <Code html={of.signature} />}
		</li>
	);
}

type Props = { model: Model; stack: string[]; onBack: () => void; onClose: () => void };

function Bar({ item, stack, onBack, onClose }: Omit<Props, "model"> & { item: Entry }) {
	return (
		<div className="sticky top-0 z-10 flex items-center gap-2 border-b border-line bg-surface px-4 py-2.5">
			{stack.length > 1 && (
				<button className={button} onClick={onBack} aria-label="Back">
					[&lt; back]
				</button>
			)}
			<KindIcon kind={item.kind} className="size-5" />
			<h2 className="min-w-0 truncate font-mono font-semibold" translate="no">
				{item.name}
			</h2>
			<a
				href={`#${item.path}`}
				data-go
				className={`${button} ml-auto flex items-center gap-1.5 text-xs`}
			>
				[open page]
			</a>
			<button className={button} onClick={onClose} aria-label="Close">
				[x]
			</button>
		</div>
	);
}

export function Peek(props: Props) {
	const { model, stack } = props;
	const item = model.byPath.get(stack[stack.length - 1])!;
	const of = useMemo(() => describe(item.index, model, item.path), [model, item]);
	const members = model.children.get(item.path) ?? [];
	const types = members.filter((member) => !isInline(member));
	const inline = members.filter(isInline);
	return (
		<Sheet title={item.path} onClose={props.onClose}>
			<Bar {...props} item={item} />
			<div key={item.path} className="enter space-y-4 p-4">
				<div className="font-mono text-xs text-muted">{item.path}</div>
				{of.docs && (
					<div className="prose text-sm" dangerouslySetInnerHTML={{ __html: of.docs }} />
				)}
				{of.fields.length > 0 && <Members items={of.fields} kind="field" />}
				{types.length > 0 && <Rows items={types} />}
				{inline.length > 0 && (
					<ul className="divide-y divide-line border-t border-line">
						{inline.map((member) => (
							<Method key={member.path} model={model} item={member} />
						))}
					</ul>
				)}
			</div>
		</Sheet>
	);
}
