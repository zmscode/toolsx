import { CopyButton } from "./CopyButton";

const textOf = (html: string) =>
	new DOMParser().parseFromString(html, "text/html").body.textContent ?? "";

/** A block of code. The HTML is from `main.wasm`, which escapes the files. */
export function Code({ html }: { html: string }) {
	return (
		<div className="code-block group relative" translate="no">
			<pre className="overflow-x-auto px-3.5 py-2.5 font-mono text-[13px] leading-6">
				<code dangerouslySetInnerHTML={{ __html: html }} />
			</pre>
			<CopyButton value={textOf(html)} />
		</div>
	);
}
