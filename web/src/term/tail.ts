// The trail behind the cursor, as the `cursor_tail` shader of the reader's Ghostty
// draws it: the front jumps, and the back follows in 90 ms.

import type { Terminal } from "@xterm/xterm";

const DURATION = 90;
const ease = (x: number) => Math.sqrt(1 - (x - 1) ** 2);

export function trail(term: Terminal, screen: HTMLElement) {
	const canvas = document.createElement("canvas");
	canvas.className = "cursor-trail";
	screen.append(canvas);
	const pen = canvas.getContext("2d")!;
	let last = { x: 0, y: 0 };
	let frame = 0;
	let timer = 0;

	const draw = () => {
		const box = screen.getBoundingClientRect();
		const [w, h] = [box.width / term.cols, box.height / term.rows];
		const next = { x: term.buffer.active.cursorX * w, y: term.buffer.active.cursorY * h };
		const from = last;
		last = next;
		const distance = Math.hypot(next.x - from.x, next.y - from.y);
		// A short step needs no trail, and a full-screen program has no cursor.
		if (distance < h * 1.5 || !box.width || term.buffer.active.type === "alternate") return;
		canvas.width = box.width * devicePixelRatio;
		canvas.height = box.height * devicePixelRatio;
		canvas.style.width = `${box.width}px`;
		canvas.style.height = `${box.height}px`;
		const start = performance.now();
		const step = (now: number) => {
			const done = Math.min(1, (now - start) / DURATION);
			const x = from.x + (next.x - from.x) * ease(done);
			const y = from.y + (next.y - from.y) * ease(done);
			pen.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0);
			pen.clearRect(0, 0, box.width, box.height);
			if (done === 1) return;
			pen.fillStyle = term.options.theme?.cursor ?? "white";
			pen.globalAlpha = 0.6;
			pen.beginPath();
			pen.moveTo(x, y);
			pen.lineTo(next.x, next.y);
			pen.lineTo(next.x, next.y + h);
			pen.lineTo(x, y + h);
			pen.fill();
			frame = requestAnimationFrame(step);
		};
		cancelAnimationFrame(frame);
		frame = requestAnimationFrame(step);
	};
	// The cursor moves many times in one write, so look when it stops.
	term.onCursorMove(() => {
		clearTimeout(timer);
		timer = window.setTimeout(draw, 12);
	});
}
