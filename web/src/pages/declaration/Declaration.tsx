// The page of a module or a type. Its functions, constants and error sets are all
// on it, so a reader opens one page and searches it.

import { useEffect, useMemo, useRef, useState } from "react";
import { Body } from "../../components/Body";
import { Code } from "../../components/Code";
import { Heading } from "../../components/Heading";
import { Members } from "../../components/Members";
import { Rows } from "../../components/Rows";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "../../components/ui/tabs";
import { type Description, describe } from "../../lib/describe";
import { examples, part, task } from "../../lib/examples";
import { type Entry, type Model, parse } from "../../lib/model";
import { useOverview } from "../../lib/useOverview";
import { jump } from "../../lib/motion";
import * as zig from "../../lib/zig";
import { Overview, Prose } from "../Overview";
import { Examples } from "./Examples";
import { Index } from "./Index";
import { Reference } from "./Reference";
import { Title } from "./Title";

/** The first paragraph of a doc comment, and the rest. */
function firstParagraph(html: string): [string, string] {
	const body = parse(html);
	const first = body.querySelector(":scope > p:first-child");
	first?.remove();
	return [first?.outerHTML ?? "", body.innerHTML.trim()];
}

/** Goes to the member in the address, or to the top of a new page. */
function useTarget(target: string | undefined, show: () => void) {
	// A new page is at its target at once. On the same page, the reader sees the way.
	const shown = useRef(false);
	useEffect(() => {
		const smooth = shown.current;
		shown.current = true;
		// The braces matter: a scroll gives a promise, which is not a cleanup.
		if (!target) {
			scrollTo({ top: 0 });
			return;
		}
		show();
		requestAnimationFrame(() => {
			const found = document.getElementById(target);
			if (found) jump(found, smooth);
		});
	}, [target]);
}

function related(model: Model, item: Entry | undefined) {
	if (!item?.tags.length) return [];
	const shares = (other: Entry) =>
		other !== item && other.tags.some((tag) => item.tags.includes(tag));
	return model.entries.filter(shares).slice(0, 8);
}

type ReferenceProps = { model: Model; path: string; of: Description; defaults: string };

function ReferenceTab({ model, path, of, defaults }: ReferenceProps) {
	const members = model.children.get(path) ?? [];
	const [summary, rest] = firstParagraph(of.docs);
	const same = related(model, model.byPath.get(path));
	return (
		<>
			{of.signature && (
				<>
					<h2 className="heading">Synopsis</h2>
					<Code html={of.signature} />
				</>
			)}
			<h2 className="heading">Description</h2>
			{summary && (
				<div className="prose lead mt-4" dangerouslySetInnerHTML={{ __html: summary }} />
			)}
			{members.length > 3 && <Index members={members} />}
			<div className="mt-3">
				<Body of={{ ...of, signature: "", docs: rest }} source={of.kind !== "module"} />
			</div>
			{of.fields.length > 0 && (
				<>
					<Heading kind="field" count={of.fields.length}>
						Fields
					</Heading>
					<Members items={of.fields} kind="field" />
				</>
			)}
			{defaults && (
				<>
					<Heading>Defaults</Heading>
					<Prose model={model} path={path} text={defaults.replace(/^## .*\n/, "")} />
				</>
			)}
			<Reference model={model} members={members} />
			{same.length > 0 && (
				<>
					<Heading>Related</Heading>
					<Rows items={same} full />
				</>
			)}
		</>
	);
}

type Props = { model: Model; path: string; target?: string; onTag: (tag: string) => void };

export function Declaration({ model, path, target, onTag }: Props) {
	const item = model.byPath.get(path);
	const overview = useOverview(model, item);
	const [tab, setTab] = useState("reference");
	useTarget(target, () => setTab("reference"));
	const of = useMemo(() => {
		const start = item?.index ?? zig.find(path);
		return start === null ? null : describe(start, model, path);
	}, [model, item, path]);
	const shown = useMemo(() => examples(model, model.children.get(path) ?? []), [model, path]);
	if (!of) return <p className="text-muted">No declaration has the name {path}.</p>;
	// The examples in the comment of the page itself.
	const blocks = [...parse(of.docs).querySelectorAll("pre")];
	const intro = blocks.map((block) => block.outerHTML).join("");
	const whole = task(overview ?? "");
	const hasExamples = shown.found.length > 0 || whole !== "" || intro !== "";

	return (
		<Tabs value={tab} onValueChange={setTab}>
			<Title model={model} path={path} of={of} onTag={onTag} />
			{(overview || hasExamples) && (
				<TabsList aria-label="Views">
					<TabsTrigger value="reference"> Reference
					</TabsTrigger>
					{overview && (
						<TabsTrigger value="guide"> Guide
						</TabsTrigger>
					)}
					{hasExamples && (
						<TabsTrigger value="examples"> Examples{" "}
							{shown.found.length > 0 && <span className="count">{shown.found.length}</span>}
						</TabsTrigger>
					)}
				</TabsList>
			)}
			<TabsContent value="reference" className="mt-4">
				<ReferenceTab model={model} path={path} of={of} defaults={part(overview ?? "", "Defaults")} />
			</TabsContent>
			<TabsContent value="guide">
				{overview && <Overview model={model} path={path} text={overview} />}
			</TabsContent>
			<TabsContent value="examples">
				<Examples model={model} path={path} intro={intro} whole={whole} {...shown} />
			</TabsContent>
		</Tabs>
	);
}
