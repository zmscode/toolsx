// The prompt of the reader's `starship.toml`, with its glyphs.

import { readEnv } from "../lib/env";
import { ESC, width } from "./ansi";

// The slots of `palette.ts` for the colours of the segments.
const ORANGE = 16;
const YELLOW = 17;
const GREEN = 18;
const BLUE = 19;
const LIGHTER = 20;
const LIGHT = 21;
const CANVAS = 22;

const fg = (slot: number) => `${ESC}[38;5;${slot}m`;
const bg = (slot: number) => `${ESC}[48;5;${slot}m`;
const END = `${ESC}[0m`;

const ROUND_LEFT = "\u{e0b6}";
const ROUND_RIGHT = "\u{e0b4}";
const ARROW = "\u{e0b0}";
const APPLE = "\u{f0035}";
const FOLDER = "\u{f024b}";
const BRANCH = "\u{f418}";
const ZIG = "\u{e8ef}";

/** `directory` is from the root of the project, such as `stdx/fmt`. */
export function prompt(directory: string, size: number, at = new Date()) {
	const { user, branch, zig } = readEnv();
	const segments: [number, string][] = [
		[ORANGE, `${APPLE}  ${user} `],
		[YELLOW, ` ${FOLDER}/${directory} `],
	];
	if (branch && size > 45) segments.push([GREEN, ` ${BRANCH} ${branch} `]);
	if (zig && size > 60) segments.push([BLUE, ` ${ZIG} v${zig} `]);

	let left = ` ${fg(ORANGE)}${ROUND_LEFT}`;
	segments.forEach(([colour, text], index) => {
		const next = segments[index + 1]?.[0] ?? LIGHTER;
		left += `${bg(colour)}${fg(CANVAS)}${ESC}[1m${text}${END}${bg(next)}${fg(colour)}${ARROW}`;
	});
	left += `${END}${fg(LIGHTER)}${ROUND_RIGHT}${END}`;

	const time = at.toLocaleTimeString("en-US");
	const right = `${fg(LIGHT)}${ROUND_LEFT}${bg(LIGHT)}${ESC}[39;1m ${time} ${END}${fg(LIGHT)}${ROUND_RIGHT}${END} `;
	const gap = size - width(left) - width(right);
	return gap > 0 ? left + " ".repeat(gap) + right : left;
}

export const CHEVRON = `${ESC}[1;32m\u{f101}${END} `;
