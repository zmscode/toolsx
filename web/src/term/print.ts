// Output comes in line by line, as from a program that runs. It takes a third of a
// second at most, and a key writes the rest at once.

import { animate } from "motion/react";
import { reduced } from "../lib/motion";

/** Writes `text` in steps, then calls `done`. Returns the way to end it now. */
export function print(text: string, write: (part: string) => void, done: () => void) {
	const lines = text.split(/(?<=\n)/);
	let at = 0;
	let ended = false;
	const upTo = (count: number) => {
		while (at < Math.min(count, lines.length)) write(lines[at++]);
	};
	const end = () => {
		if (ended) return;
		ended = true;
		run?.stop();
		upTo(lines.length);
		done();
	};
	// A short answer comes at once.
	const run =
		lines.length > 4 && !reduced()
			? animate(0, lines.length, {
					duration: Math.min(0.32, lines.length * 0.015),
					ease: "linear",
					onUpdate: upTo,
					onComplete: end,
				})
			: undefined;
	if (!run) end();
	return end;
}
