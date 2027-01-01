// The pages that are lists of names: the index, the marks and the history.

import { KindIcon } from "../components/KindIcon";
import { marks, visited } from "../lib/marks";
import type { Entry, Model } from "../lib/model";

function List({ items }: { items: Entry[] }) {
	return (
		<ul className="indent">
			{items.map((item) => (
				<li key={item.path} className="listing">
					<a href={`#${item.path}`} className="truncate">
						<KindIcon kind={item.kind} /> {item.path}
					</a>
					<span className="truncate text-muted">{item.summary}</span>
				</li>
			))}
		</ul>
	);
}

function Index({ model }: { model: Model }) {
	const letters = new Map<string, Entry[]>();
	const sorted = [...model.entries].sort((a, b) => a.name.localeCompare(b.name));
	for (const item of sorted) {
		const letter = item.name[0].toUpperCase();
		letters.set(letter, [...(letters.get(letter) ?? []), item]);
	}
	return (
		<>
			<p className="indent">
				{[...letters.keys()].map((letter) => (
					<button
						key={letter}
						className="word"
						onClick={() => document.getElementById(`~${letter}`)?.scrollIntoView()}
					>
						{letter}
					</button>
				))}
			</p>
			{[...letters].map(([letter, items]) => (
				<section key={letter}>
					<h2 id={`~${letter}`} className="heading">
						{letter}
					</h2>
					<List items={items} />
				</section>
			))}
		</>
	);
}

const SAVED = {
	marks: [marks, "No page has a mark. Press m on a page."],
	history: [visited, "You did not open a page yet."],
} as const;

export function Lists({ model, name }: { model: Model; name: string }) {
	if (name === "index") return <Index model={model} />;
	const [read, none] = SAVED[name === "marks" ? "marks" : "history"];
	const items = read().flatMap((path) => model.byPath.get(path) ?? []);
	return (
		<section>
			<h2 className="heading">{name}</h2>
			{items.length ? <List items={items} /> : <p className="indent">{none}</p>}
		</section>
	);
}
