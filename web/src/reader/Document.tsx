// The page at the left: the list of the modules, or the `.md` file of one.

import type { MouseEvent } from "react";
import { Decode, DecodedHeading } from "../fx/Decode";
import type { Entry, Model } from "../lib/model";
import type { Group, Guide } from "./guide";
import { Text } from "./Text";

/** A click on a row opens its first name, also beside the name. */
function openRow(event: MouseEvent<HTMLLIElement>) {
	if ((event.target as HTMLElement).closest("a, button") || getSelection()?.toString()) return;
	event.currentTarget.querySelector("a")?.click();
}

/** Names at the left and what they are at the right. */
function Names({ items }: { items: Entry[] }) {
	return (
		<ul className="names print">
			{items.map((item) => (
				<li key={item.path} className="row" onClick={openRow}>
					<a className="row-name mono" href={`#${item.path}`}>
						{item.name}
					</a>
					<span className="row-text">{item.summary}</span>
				</li>
			))}
		</ul>
	);
}

export function Index({ model }: { model: Model }) {
	const project = model.entries[0];
	const modules = model.children.get(project.path) ?? [];
	return (
		<>
			<h1>
				<Decode text={project.name} />
			</h1>
			<div className="lead">{project.summary}</div>
			<DecodedHeading text="Modules" />
			<Names items={modules} />
		</>
	);
}

type GroupProps = { model: Model; path: string; of: Group; id: string };

function Grouped({ model, path, of, id }: GroupProps) {
	// Under the heading of a type, a short name is most often one of its members.
	const type = `${path}.${of.title.replaceAll("`", "")}`;
	const scope = model.children.has(type) ? type : path;
	const text = (value: string) => <Text model={model} path={scope} text={value} inline />;
	return (
		<div id={id} data-heading>
			<h3>{of.title.replaceAll("`", "")}</h3>
			{of.rows.length > 0 && (
				<ul className="names print">
					{of.rows.map((row) =>
					row.names ? (
						<li key={row.names} className="row" onClick={openRow}>
							<div className="row-name mono">{text(row.names)}</div>
							<div className="row-text">{text(row.text)}</div>
						</li>
					) : (
						<li key={row.text} className="row row-plain">
							{text(row.text)}
						</li>
					),
				)}
				</ul>
			)}
			{of.rest && <Text model={model} path={scope} text={of.rest} />}
		</div>
	);
}

type Props = { model: Model; path: string; of: Guide };

export function Module({ model, path, of }: Props) {
	const members = model.children.get(path) ?? [];
	return (
		<>
			<h1>
				<Decode text={path.slice(path.lastIndexOf(".") + 1)} />
			</h1>
			<div className="lead">
				<Text model={model} path={path} text={of.lead || (model.byPath.get(path)?.summary ?? "")} />
			</div>
			{of.sections.map((section) => (
				<section key={section.id} id={section.id} data-heading>
					<DecodedHeading text={section.title} />
					{section.groups.length ? (
						<>
							{section.intro && <Text model={model} path={path} text={section.intro} />}
							{section.groups.map((each) => (
								<Grouped
									key={each.id}
									id={`${section.id}-${each.id}`}
									model={model}
									path={path}
									of={each}
								/>
							))}
						</>
					) : (
						<Text model={model} path={path} text={section.body} />
					)}
				</section>
			))}
			{members.length > 0 && (
				<details className="all">
					<summary>
						All {members.length} names in {path.slice(path.lastIndexOf(".") + 1)}
					</summary>
					<Names items={members} />
				</details>
			)}
		</>
	);
}
