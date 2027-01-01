// What is in a directory of `ls`, as a small terminal beside the pointer.

import { createPortal } from "react-dom";
import { home, isDirectory, look, members } from "../lib/kinds";
import type { Model } from "../lib/model";

export type Point = { path: string; x: number; y: number };

const ROWS = 12;
const WIDTH = 340;

export function Hover({ model, at }: { model: Model; at: Point }) {
	const item = model.byPath.get(at.path);
	if (!item) return null;
	const found = members(model, item);
	const shown = found.slice(0, ROWS);
	// It stays inside the browser's window.
	const tall = 90 + shown.length * 20;
	const left = Math.max(8, Math.min(at.x + 16, innerWidth - WIDTH - 8));
	const top = at.y + 14 + tall > innerHeight ? Math.max(8, at.y - tall - 10) : at.y + 14;
	return createPortal(
		<div key={at.path} className="hover" style={{ left, top, width: WIDTH }} aria-hidden>
			<div className="hover-title">
				<i />
				<i />
				<i />
				<span>ls {home(item.path)}</span>
			</div>
			<div className="hover-body print">
				{shown.map((each) => (
					<div key={each.path} style={{ color: look(each).css }}>
						<span>{look(each).icon}</span> {each.name}
						{isDirectory(model, each) && <em>/</em>}
					</div>
				))}
				{!found.length && <div className="hover-none">nothing inside</div>}
				{found.length > ROWS && <div className="hover-none">and {found.length - ROWS} more</div>}
			</div>
			<div className="hover-foot">click: open beside · ⌘click: editor</div>
		</div>,
		document.body,
	);
}
