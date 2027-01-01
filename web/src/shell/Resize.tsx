// The edges of the window, which the reader can drag to change its size.

import type { PointerEvent } from "react";

export type Size = { width: number; height: number };

const LEAST: Size = { width: 360, height: 240 };
// Each edge or corner, as the way it grows in x and in y.
const EDGES = [
	["n", 0, -1],
	["s", 0, 1],
	["e", 1, 0],
	["w", -1, 0],
	["ne", 1, -1],
	["nw", -1, -1],
	["se", 1, 1],
	["sw", -1, 1],
] as const;

type Props = { drop?: boolean; onSize: (size: Size | undefined) => void };

export function Resize({ drop, onSize }: Props) {
	const drag = (x: number, y: number) => (start: PointerEvent<HTMLElement>) => {
		start.preventDefault();
		const handle = start.currentTarget;
		const box = handle.parentElement!.getBoundingClientRect();
		handle.setPointerCapture(start.pointerId);
		handle.parentElement!.classList.add("ghostty-dragged");
		// The window stays in the middle, so it grows at both sides: twice the way.
		// The drop-down stays at the top.
		const move = (event: globalThis.PointerEvent) => {
			const tall = drop ? 1 : 2;
			const width = box.width + (event.clientX - start.clientX) * x * 2;
			const height = box.height + (event.clientY - start.clientY) * y * tall;
			onSize({
				width: Math.min(innerWidth, Math.max(LEAST.width, width)),
				height: Math.min(innerHeight, Math.max(LEAST.height, height)),
			});
		};
		const end = () => {
			handle.removeEventListener("pointermove", move);
			handle.parentElement!.classList.remove("ghostty-dragged");
		};
		handle.addEventListener("pointermove", move);
		handle.addEventListener("lostpointercapture", end, { once: true });
	};
	return EDGES.filter(([name]) => !drop || name === "s").map(([name, x, y]) => (
		<i
			key={name}
			aria-hidden
			className={`resize resize-${name}`}
			onPointerDown={drag(x, y)}
			// Twice on an edge gives the window its first size again.
			onDoubleClick={() => onSize(undefined)}
		/>
	));
}
