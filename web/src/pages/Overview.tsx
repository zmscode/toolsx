// The overview of a module, which is `<name>/<name>.md` in the sources. A `###`
// heading and its list under "What is in it" become one card.

import Markdown, { type Components } from "react-markdown";
import remarkGfm from "remark-gfm";
import { highlightAs, languageOf } from "../lib/highlight";
import { link } from "../lib/link";
import type { Model } from "../lib/model";
import { CopyButton } from "../components/CopyButton";

const components = (model: Model, path: string): Components => ({
	pre: ({ children }) => <>{children}</>,
	code({ className, children }) {
		const text = String(children).replace(/\n$/, "");
		const block = className || text.includes("\n");
		if (!block) {
			const target = `${path}.${text}`;
			const code = <code>{text}</code>;
			return model.byPath.has(target) ? <a href={`#${target}`}>{code}</a> : code;
		}
		const language = languageOf(className);
		const html = highlightAs(text, language);
		// Only Zig has names that can have a page.
		const linked = !language || language === "zig" ? link(html, model, path, true) : html;
		return (
			<div className="group relative">
				<pre>
					<code dangerouslySetInnerHTML={{ __html: linked }} />
				</pre>
				<CopyButton value={text} />
			</div>
		);
	},
});

type Card = { title: string; names: { name: string; line: string }[] };

function cards(text: string): Card[] {
	return text
		.split(/^### /m)
		.slice(1)
		.map((part) => {
			const [title, ...rest] = part.split("\n");
			const items = rest.join("\n").split(/^- /m).slice(1);
			const names = items.flatMap((item) => {
				const line = item.replace(/\s+/g, " ").replaceAll("`", "").trim();
				return [...item.matchAll(/`([^`]+)`/g)].map((found) => ({ name: found[1], line }));
			});
			return { title, names };
		});
}

/** A part of an overview, as it is. */
export function Prose({ model, path, text }: { model: Model; path: string; text: string }) {
	return (
		<div className="prose mt-3">
			<Markdown remarkPlugins={[remarkGfm]} components={components(model, path)}>
				{text}
			</Markdown>
		</div>
	);
}

export function Overview({ model, path, text }: { model: Model; path: string; text: string }) {
	const shown = components(model, path);
	// The first heading is the title of the page.
	const sections = text.replace(/^# .*\n/, "").split(/^(?=## )/m);
	return (
		<div className="prose mt-6">
			{sections.map((section, at) => {
				const grid = section.startsWith("## What is in it") ? cards(section) : [];
				if (grid.length === 0) {
					return (
						<Markdown key={at} remarkPlugins={[remarkGfm]} components={shown}>
							{section}
						</Markdown>
					);
				}
				return (
					<div key={at}>
						<h2>What is in it</h2>
						<div className="mt-4 grid gap-3 sm:grid-cols-2">
							{grid.map((card) => (
								<div
									key={card.title}
									className="rounded-xl border border-line bg-surface p-4"
								>
									<div className="text-sm font-semibold">{card.title}</div>
									<div className="mt-3 flex flex-wrap gap-1.5">
										{card.names.map(({ name, line }) => {
											const target = `${path}.${name}`;
											return (
												<a
													key={name}
													title={line}
													href={
														model.byPath.has(target)
															? `#${target}`
															: undefined
													}
													className="chip"
												>
													{name}
												</a>
											);
										})}
									</div>
								</div>
							))}
						</div>
					</div>
				);
			})}
		</div>
	);
}
