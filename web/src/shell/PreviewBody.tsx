// What a hover card says about a declaration, so a reader can review it without
// a change of page.

import { type IconKind, KindIcon } from "../components/KindIcon";
import type { Description } from "../lib/describe";
import { type Entry, type Model, parse } from "../lib/model";

const NAMES_MAX = 10;
const ROWS_MAX = 6;

const More = ({ count }: { count: number }) =>
	count > 0 ? <div className="text-[11px] text-muted">and {count} more</div> : null;

type PartProps = { title: string; kind: IconKind; children: React.ReactNode };

const Part = ({ title, kind, children }: PartProps) => (
	<div className="mt-2.5">
		<div className="mb-1 flex items-center gap-1 text-[11px] font-bold uppercase tracking-wide text-accent">
			<KindIcon kind={kind} className="size-3.5" />
			{title}
		</div>
		{children}
	</div>
);

// Each row is the code of a field or a parameter, and its comment.
function Members({ title, kind, items }: { title: string; kind: IconKind; items: string[] }) {
	if (!items.length) return null;
	const rows = items.slice(0, ROWS_MAX).map((html) => {
		const body = parse(html);
		const code = body.querySelector("pre")?.innerHTML ?? "";
		return { code, note: body.querySelector("p")?.textContent ?? "" };
	});
	return (
		<Part title={title} kind={kind}>
			{rows.map(({ code, note }, at) => (
				<div key={at} className="py-0.5">
					<pre
						className="whitespace-pre-wrap font-mono text-xs"
						dangerouslySetInnerHTML={{ __html: code }}
					/>
					{note && <div className="truncate text-xs text-muted">{note}</div>}
				</div>
			))}
			<More count={items.length - ROWS_MAX} />
		</Part>
	);
}

type NamesProps = { title: string; kind: IconKind; names: string[] };

function Names({ title, kind, names }: NamesProps) {
	if (!names.length) return null;
	return (
		<Part title={title} kind={kind}>
			<div className="flex flex-wrap gap-1">
				{names.slice(0, NAMES_MAX).map((name) => (
					<span key={name} className={`chip ${kind === "errors" ? "text-error" : ""}`}>
						{name}
					</span>
				))}
			</div>
			<More count={names.length - NAMES_MAX} />
		</Part>
	);
}

// The members of a module or a type, by what they are.
function Inside({ model, item }: { model: Model; item: Entry }) {
	const members = model.children.get(item.path) ?? [];
	const of = (...kinds: Entry["kind"][]) =>
		members.filter((member) => kinds.includes(member.kind)).map((member) => member.name);
	return (
		<>
			<Names title="Types" kind="type" names={of("type", "module")} />
			<Names title="Functions" kind="function" names={of("function")} />
			<Names title="Constants" kind="constant" names={of("constant")} />
		</>
	);
}

export function PreviewBody({ model, item, of }: { model: Model; item: Entry; of: Description }) {
	const first = parse(of.docs).querySelector(":scope > p")?.innerHTML;
	const errors = of.failures.map(({ name }) => name).filter(Boolean);
	return (
		<>
			{of.signature && (
				<pre className="code-block mt-2 whitespace-pre-wrap px-2.5 py-1.5 font-mono text-xs">
					<code dangerouslySetInnerHTML={{ __html: of.signature }} />
				</pre>
			)}
			{first ? (
				<p className="prose mt-2 text-[13px]" dangerouslySetInnerHTML={{ __html: first }} />
			) : (
				<p className="mt-2 text-[13px] text-muted">No comment.</p>
			)}
			{/* A constant says most by its own line of code. */}
			{item.kind === "constant" && of.source && (
				<pre className="code-block mt-2 max-h-28 overflow-hidden px-2.5 py-1.5 font-mono text-xs">
					<code dangerouslySetInnerHTML={{ __html: of.source }} />
				</pre>
			)}
			<Members title="Parameters" kind="parameter" items={of.params} />
			<Members title="Fields" kind="field" items={of.fields} />
			<Names title="Errors" kind="errors" names={errors} />
			<Inside model={model} item={item} />
			<div className="mt-2.5 border-t border-line pt-1.5 font-mono text-[11px] text-muted">
				{of.file}
				{of.line && item.kind !== "module" && `:${of.line}`}
			</div>
		</>
	);
}
