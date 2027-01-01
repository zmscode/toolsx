// A table of fields or parameters: the code on the left, and what it is on the
// right. The HTML is from `main.wasm`.

import { parse } from "../lib/model";
import { KindIcon } from "./KindIcon";

// A single `=` and all after it, without the comma of the line.
const DEFAULT = /(?<![=!<>])=(?![=>])\s*([\s\S]+?),?\s*$/;

type Kind = "field" | "parameter";

function Member({ html, kind }: { html: string; kind: Kind }) {
	const body = parse(html);
	const pre = body.querySelector("pre");
	pre?.remove();
	const value = kind === "field" ? DEFAULT.exec(pre?.textContent ?? "")?.[1] : undefined;
	// An undocumented member can leave empty elements.
	const note = body.textContent?.trim() ? body.innerHTML : "";
	return (
		<div className="pair-row">
			<div className="key-cell flex items-start gap-2">
				<KindIcon kind={kind} className="mt-0.5 size-4" />
				<pre
					className="min-w-0 whitespace-pre-wrap break-words font-mono text-[13px]"
					dangerouslySetInnerHTML={{ __html: pre?.innerHTML ?? "" }}
				/>
			</div>
			<div className="member px-3.5 py-2">
				{note ? (
					<div dangerouslySetInnerHTML={{ __html: note }} />
				) : (
					<p className="text-muted/70">No comment.</p>
				)}
				{value && (
					<div className="mt-1.5 flex items-baseline gap-1.5 text-xs">
						<span className="badge badge-strong py-0">Default</span>
						<code className="break-all font-mono">{value}</code>
					</div>
				)}
			</div>
		</div>
	);
}

export function Members({ items, kind }: { items: string[]; kind: Kind }) {
	return (
		<div className="pair-box">
			{items.map((html, at) => (
				<Member key={at} html={html} kind={kind} />
			))}
		</div>
	);
}
