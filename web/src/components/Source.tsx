// A file, or a part of one, with its line numbers.

import { useState } from "react";

export function Source({ html, lines }: { html: string; lines: string }) {
	return (
		<div
			className="code-block flex overflow-x-auto font-mono text-[13px] leading-6"
			translate="no"
		>
			<pre
				aria-hidden
				className="line-numbers sticky left-0 select-none border-r border-line bg-code px-3 py-2.5 text-right tabular-nums text-muted"
				dangerouslySetInnerHTML={{ __html: lines }}
			/>
			<pre className="px-3 py-2.5">
				<code dangerouslySetInnerHTML={{ __html: html }} />
			</pre>
		</div>
	);
}

// The source is long, so it is only in the page while it is open.
export function SourceToggle({ html, lines }: { html: string; lines: string }) {
	const [open, setOpen] = useState(false);
	return (
		<div className="mt-3">
			<button onClick={() => setOpen(!open)} aria-expanded={open} className="word">
				{open ? "hide source code" : "show source code"}
			</button>
			{open && (
				<div className="mt-2">
					<Source html={html} lines={lines} />
				</div>
			)}
		</div>
	);
}
