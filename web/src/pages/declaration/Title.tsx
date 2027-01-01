// The NAME section of a page: what it is, how large it is and where it is.

import { useEffect, useState } from "react";
import { FileLink } from "../../components/FileLink";
import { Tags } from "../../components/Tags";
import { Decode } from "../../fx/Decode";
import { isMarked } from "../../lib/commands";
import type { Description } from "../../lib/describe";
import { toggleMark } from "../../lib/marks";
import type { Model } from "../../lib/model";
import { stats } from "../../lib/stats";

type Props = { model: Model; path: string; of: Description; onTag: (tag: string) => void };

function Mark({ path }: { path: string }) {
	const [marked, setMarked] = useState(() => isMarked(path));
	useEffect(() => {
		const read = () => setMarked(isMarked(path));
		addEventListener("markschange", read);
		return () => removeEventListener("markschange", read);
	}, [path]);
	return (
		<button className="word" aria-pressed={marked} onClick={() => toggleMark(path)}>
			{marked ? "* marked" : "mark"}
		</button>
	);
}

export function Title({ model, path, of, onTag }: Props) {
	const item = model.byPath.get(path);
	const parts = path.split(".");
	const numbers = item ? stats(model, item).counts.join(", ") : "";
	return (
		<header>
			<h2 className="heading">Name</h2>
			<div className="indent">
				<h1 translate="no">
					{parts.slice(0, -1).map((part, at) => (
						<span key={at}>
							<a href={`#${parts.slice(0, at + 1).join(".")}`} data-go>
								{part}
							</a>
							.
						</span>
					))}
					<strong>
						<Decode text={parts[parts.length - 1]} />
					</strong>
					{" - "}
					<span>{item?.summary || of.kind}</span>
				</h1>
				<div className="meta">
					<span className="text-accent">{of.kind}</span>
					{numbers && <span>{numbers}</span>}
					<FileLink file={of.file} line={of.kind === "module" ? undefined : of.line} />
					<Mark path={path} />
					{item && item.tags.length > 0 && <Tags tags={item.tags} onTag={onTag} />}
				</div>
			</div>
		</header>
	);
}
