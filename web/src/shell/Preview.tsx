// A small card about the name under the pointer, so a reader need not leave the
// page to know what it is.

import { AnimatePresence } from "motion/react";
import * as m from "motion/react-m";
import { useEffect, useMemo, useState } from "react";
import { KindIcon } from "../components/KindIcon";
import { describe } from "../lib/describe";
import { type Entry, type Model, entry } from "../lib/model";
import { QUICK } from "../lib/motion";
import { place } from "../lib/place";
import * as zig from "../lib/zig";
import { PreviewBody } from "./PreviewBody";

const LINKS = "a.ref, .prose a, a.index-link, a.chip";
const DELAY_MS = 250;
// The time to move the pointer from a name to its card.
const GRACE_MS = 450;
const WIDTH = 460;

type Shown = { item: Entry; box: DOMRect };

function find(model: Model, anchor: Element): Entry | undefined {
	const href = anchor.getAttribute("href");
	if (!href?.startsWith("#") || href.startsWith("#src/")) return;
	const path = decodeURIComponent(href.slice(1));
	const found = place(model, path);
	const known = model.byPath.get(found.target ?? found.page);
	// A name of `std` is not in the model.
	const index = known ? null : zig.find(path);
	return index === null ? known : entry(path, path.slice(path.lastIndexOf(".") + 1), index);
}

// The pointer and the keyboard both show a card. It stays while the pointer is on
// it. A move away, a click on a link or a new page takes it away.
function useHovered(model: Model) {
	const [shown, setShown] = useState<Shown | null>(null);
	useEffect(() => {
		let opening = 0;
		let closing = 0;
		const stay = () => {
			clearTimeout(opening);
			clearTimeout(closing);
		};
		const hide = () => {
			stay();
			setShown(null);
		};
		const show = (event: Event) => {
			const target = event.target as Element;
			// On the card, and so also on a link in it.
			if (target.closest?.(".preview")) return stay();
			const anchor = target.closest?.(LINKS);
			const item = anchor && find(model, anchor);
			if (!item) return;
			stay();
			opening = window.setTimeout(() => setShown({ item, box: anchor.getBoundingClientRect() }), DELAY_MS);
		};
		const leave = (event: Event) => {
			const from = (event.target as Element).closest?.(`.preview, ${LINKS}`);
			if (!from || from.contains((event as MouseEvent).relatedTarget as Node)) return;
			stay();
			closing = window.setTimeout(hide, GRACE_MS);
		};
		const click = (event: Event) => {
			const target = event.target as Element;
			if (!target.closest?.(".preview") || target.closest("a")) hide();
		};
		const key = (event: Event) => (event as KeyboardEvent).key === "Escape" && hide();
		const events = { mouseover: show, focusin: show, mouseout: leave, focusout: leave, click, keydown: key };
		for (const [name, run] of Object.entries(events)) document.addEventListener(name, run);
		addEventListener("scroll", hide, { passive: true });
		addEventListener("hashchange", hide);
		return () => {
			hide();
			for (const [name, run] of Object.entries(events)) document.removeEventListener(name, run);
			removeEventListener("scroll", hide);
			removeEventListener("hashchange", hide);
		};
	}, [model]);
	return shown;
}

// Below the name, or above it when there is more room there.
function position(box: DOMRect) {
	const left = Math.max(8, Math.min(box.left, innerWidth - WIDTH - 8));
	const below = innerHeight - box.bottom - 14;
	const above = box.top - 14;
	return below >= Math.min(above, 360)
		? { left, top: box.bottom + 6, maxHeight: below }
		: { left, bottom: innerHeight - box.top + 6, maxHeight: above };
}

function Card({ model, item, box }: Shown & { model: Model }) {
	const of = useMemo(() => describe(item.index, model, item.path), [model, item]);
	return (
		<m.div
			role="tooltip"
			className="preview"
			style={{ ...position(box), width: WIDTH }}
			initial={{ opacity: 0, y: 4, scale: 0.97 }}
			animate={{ opacity: 1, y: 0, scale: 1 }}
			exit={{ opacity: 0 }}
			transition={QUICK}
		>
			<div className="flex items-center gap-2 font-mono text-[13px] font-bold">
				<KindIcon kind={item.kind} name={item.name} />
				<span className="truncate">{item.path}</span>
				<span className="badge ml-auto font-sans font-normal">{item.kind}</span>
			</div>
			<PreviewBody model={model} item={item} of={of} />
		</m.div>
	);
}

export function Preview({ model }: { model: Model }) {
	const shown = useHovered(model);
	return <AnimatePresence>{shown && <Card key={shown.item.path} model={model} {...shown} />}</AnimatePresence>;
}
