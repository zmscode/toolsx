// The panel at the right, when no name is open: the files of the modules, the
// headings of the page, and the saved names.

import type { RefObject } from "react";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "../components/ui/tabs";
import { type Entry, type Model, search } from "../lib/model";

export type Tab = "files" | "headings" | "saved";
export type Heading = { id: string; title: string; sub: boolean };

const FOLDER = "\u{f024b}";

type Props = {
	model: Model;
	page: string;
	tab: Tab;
	onTab: (tab: Tab) => void;
	headings: Heading[];
	here: string;
	onJump: (id: string) => void;
	saved: string[];
	query: string;
	onQuery: (query: string) => void;
	find: RefObject<HTMLInputElement | null>;
};

function Found({ items }: { items: Entry[] }) {
	return items.map((item) => (
		<a key={item.path} className="found" href={`#${item.path}`}>
			<span className="mono">{item.path}</span>
			<small>{item.summary}</small>
		</a>
	));
}

export function Side(props: Props) {
	const { model, page, tab, headings, saved, query, find } = props;
	const project = model.entries[0];
	const results = query ? search(model, query).slice(0, 40) : [];
	const kept = saved.flatMap((path) => model.byPath.get(path) ?? []);
	return (
		<Tabs className="side-tabs" value={tab} onValueChange={(value) => props.onTab(value as Tab)}>
			<TabsList className="reader-tabs" aria-label="Panel">
				<TabsTrigger className="reader-tab" value="files">
					Files
				</TabsTrigger>
				<TabsTrigger className="reader-tab" value="headings">
					On this page
				</TabsTrigger>
				{kept.length > 0 && (
					<TabsTrigger className="reader-tab" value="saved">
						Saved
					</TabsTrigger>
				)}
			</TabsList>
			<TabsContent className="side-body" value="files">
				<input
					ref={find}
					className="find"
					value={query}
					placeholder="Find a name"
					aria-label="Find a name"
					onChange={(event) => props.onQuery(event.target.value)}
				/>
				{query ? (
					<>
						<Found items={results} />
						{!results.length && <p className="none">No name has "{query}".</p>}
					</>
				) : (
					<nav aria-label="Files" className="print">
						<a className="folder mono" href={`#${project.path}`} aria-current={page ? undefined : "page"}>
							<span aria-hidden>{FOLDER}</span> {project.name}/
						</a>
						{(model.children.get(project.path) ?? []).map((item) => (
							<a
								key={item.path}
								className="file mono"
								href={`#${item.path}`}
								aria-current={page === item.path ? "page" : undefined}
								title={item.summary}
							>
								{item.name}
								<span className="ext">.md</span>
							</a>
						))}
					</nav>
				)}
			</TabsContent>
			<TabsContent className="side-body" value="headings">
				{headings.map((each) => (
					<button
						key={each.id}
						className={each.sub ? "heading-link heading-sub" : "heading-link"}
						aria-current={props.here === each.id ? "location" : undefined}
						onClick={() => props.onJump(each.id)}
					>
						{each.title}
					</button>
				))}
				{!headings.length && <p className="none">This page has no headings.</p>}
			</TabsContent>
			<TabsContent className="side-body" value="saved">
				<Found items={kept} />
			</TabsContent>
		</Tabs>
	);
}
