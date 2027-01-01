// The first and the last lines of a manual page.

import type { Model } from "../lib/model";

const title = (path: string, project: string) => {
	const last = path.startsWith("src/") ? path.slice(4) : path.slice(path.lastIndexOf(".") + 1);
	return `${(last.replace("~", "") || project).toUpperCase()}(3)`;
};

export function ManRule({ path, name, foot }: { path: string; name: string; foot?: boolean }) {
	return (
		<div className={`man-rule ${foot ? "man-foot" : ""}`} aria-hidden>
			<span>{foot ? name : title(path, name)}</span>
			<span>{foot ? "toolsx docs" : `${name} Library Manual`}</span>
			<span>{title(path, name)}</span>
		</div>
	);
}

export function SeeAlso({ model, path }: { model: Model; path: string }) {
	const parent = path.slice(0, path.lastIndexOf("."));
	const others = (model.children.get(parent) ?? []).filter(
		(item) => item.path !== path && (item.kind === "module" || item.kind === "type"),
	);
	if (!path.includes(".") || others.length === 0) return null;
	return (
		<section>
			<h2 className="heading">See also</h2>
			<p className="indent">
				{others.map((item, at) => (
					<span key={item.path}>
						<a href={`#${item.path}`} className="index-link">
							{item.name}
						</a>
						(3){at < others.length - 1 && ", "}
					</span>
				))}
			</p>
		</section>
	);
}
