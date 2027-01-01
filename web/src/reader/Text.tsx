// Markdown of the sources, with each name as a link.

import { memo } from "react";
import Markdown, { type Components } from "react-markdown";
import remarkGfm from "remark-gfm";
import { CopyButton } from "../components/CopyButton";
import { highlightAs, languageOf } from "../lib/highlight";
import { link } from "../lib/link";
import type { Model } from "../lib/model";

const escape = (text: string) =>
	text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

function components(model: Model, path: string): Components {
	return {
		pre: ({ children }) => <>{children}</>,
		code({ className, children }) {
			const text = String(children).replace(/\n$/, "");
			if (!className && !text.includes("\n")) {
				const html = link(`<code>${escape(text)}</code>`, model, path);
				return <span dangerouslySetInnerHTML={{ __html: html }} />;
			}
			const language = languageOf(className);
			const html = highlightAs(text, language);
			// Only Zig has names that can have a page.
			const linked = !language || language === "zig" ? link(html, model, path, true) : html;
			return (
				<div className="code">
					<pre>
						<code dangerouslySetInnerHTML={{ __html: linked }} />
					</pre>
					<CopyButton value={text} />
				</div>
			);
		},
	};
}

type Props = { model: Model; path: string; text: string; inline?: boolean };

/** `inline` is for text in a line, which has no paragraph of its own. */
export const Text = memo(function Text({ model, path, text, inline }: Props) {
	const shown = components(model, path);
	if (inline) shown.p = ({ children }) => <>{children}</>;
	return (
		<Markdown remarkPlugins={[remarkGfm]} components={shown}>
			{text}
		</Markdown>
	);
});
