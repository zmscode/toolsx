// How to use the page: first one whole task, then each member with its
// explanation.

import { Code } from "../../components/Code";
import { Errors } from "../../components/Errors";
import { FileLink } from "../../components/FileLink";
import { Heading } from "../../components/Heading";
import { KindIcon } from "../../components/KindIcon";
import type { Example, examples } from "../../lib/examples";
import { GROUPS } from "../../lib/groups";
import type { Model } from "../../lib/model";
import { Prose } from "../Overview";

function Card({ item, of }: Example) {
	return (
		<article className="card">
			<div className="card-head">
				<KindIcon kind={item.kind} className="size-4.5" />
				<h3
					data-kind={item.kind}
					id={`example:${item.path}`}
					className="scroll-mt-20 break-all font-mono text-base font-bold"
				>
					<a href={`#${item.path}`}>{item.name}</a>
				</h3>
				<FileLink file={of.file} line={of.line} />
			</div>
			<div className="p-3.5">
				{of.signature && <Code html={of.signature} />}
				{/* The whole comment, so that each block keeps the text around it. */}
				<div className="prose mt-2.5" dangerouslySetInnerHTML={{ __html: of.docs }} />
				{of.example && (
					<>
						<div className="label">From the tests</div>
						<Code html={of.example} />
					</>
				)}
				{of.failures.length > 0 && (
					<>
						<div className="label">
							<KindIcon kind="errors" />
							What can go wrong
						</div>
						<Errors failures={of.failures} />
					</>
				)}
			</div>
		</article>
	);
}

type Props = ReturnType<typeof examples> & {
	model: Model;
	path: string;
	intro: string;
	whole: string;
};

/** `intro` is the doc comment of the page, and `whole` the task of its overview. */
export function Examples({ model, path, intro, whole, found, without }: Props) {
	return (
		<div className="mt-4">
			{(intro || whole) && (
				<>
					<Heading>Start here</Heading>
					{intro && <div className="prose" dangerouslySetInnerHTML={{ __html: intro }} />}
					{whole && <Prose model={model} path={path} text={whole.replace(/^## .*\n/, "")} />}
				</>
			)}
			{GROUPS.map(([label, kind]) => {
				const group = found.filter(({ item }) => item.kind === kind);
				return group.length === 0 ? null : (
					<section key={kind}>
						<Heading kind={kind} count={group.length}>
							{label}
						</Heading>
						<div className="space-y-3">
							{group.map((example) => (
								<Card key={example.item.path} {...example} />
							))}
						</div>
					</section>
				);
			})}
			{without.length > 0 && (
				<>
					<Heading count={without.length}>No example yet</Heading>
					<div className="flex flex-wrap gap-1.5">
						{without.map((item) => (
							<a key={item.path} href={`#${item.path}`} className="chip">
								{item.name}
							</a>
						))}
					</div>
				</>
			)}
		</div>
	);
}
