// All that the docs say about one name, in the panel at the right.

import * as m from "motion/react-m";
import { useMemo } from "react";
import { Body } from "../components/Body";
import { Decode } from "../fx/Decode";
import { describe } from "../lib/describe";
import type { Model } from "../lib/model";
import * as zig from "../lib/zig";

type Props = {
	model: Model;
	path: string;
	saved: boolean;
	onBack: () => void;
	onSave: () => void;
	/** Leaves the reader for the web page of the name. */
	onPage: () => void;
};

export function Detail({ model, path, saved, onBack, onSave, onPage }: Props) {
	const of = useMemo(() => {
		// A name of `std` is not in the model, so Zig answers for it.
		const start = model.byPath.get(path)?.index ?? zig.find(path);
		return start === null ? null : describe(start, model, path);
	}, [model, path]);
	const members = model.children.get(path) ?? [];
	const at = path.lastIndexOf(".");
	return (
		<div className="detail">
			<header className="detail-head">
				<button onClick={onBack}>← Back</button>
				<button onClick={onSave} aria-pressed={saved}>
					{saved ? "★ Saved" : "☆ Save"}
				</button>
			</header>
			{/* The key puts a new name at its top, and brings it in from the side. */}
			<m.div
				key={path}
				className="detail-body"
				initial={{ opacity: 0, x: 20 }}
				animate={{ opacity: 1, x: 0 }}
				transition={{ duration: 0.2, ease: "easeOut" }}
			>
				<h2>
					<Decode text={path.slice(at + 1)} />
				</h2>
				<p className="detail-of">
					{of ? of.kind : "name"} in <span className="mono">{path.slice(0, at)}</span>
				</p>
				{of ? <Body of={of} source={of.kind !== "module"} /> : <p>No docs for this name.</p>}
				{members.length > 0 && (
					<>
						<div className="label">Inside</div>
						{members.map((item) => (
							<a key={item.path} className="found" href={`#${item.path}`}>
								<span className="mono">{item.name}</span>
								<small>{item.summary}</small>
							</a>
						))}
					</>
				)}
				<button className="detail-web" onClick={onPage}>
					Open the web page
				</button>
			</m.div>
		</div>
	);
}
