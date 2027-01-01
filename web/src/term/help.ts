// The parts that `help` is laid out with.

import { bold, green, grey, pad, wrap, yellow } from "./ansi";

export const title = (name: string, text: string) => `${bold(green(name))} ${grey(`— ${text}`)}`;
export const section = (text: string) => `\n${bold(yellow(text))}`;

/** Two columns. The second one goes below when the screen is narrow. */
export function row(left: string, right: string, size: number, side = 24) {
	if (size < 60) return `  ${left}\n${wrap(right, size, "      ")}`;
	const [first, ...rest] = wrap(right, size - side - 3).split("\n");
	const head = `  ${pad(left, side)} ${first ?? ""}`;
	return [head, ...rest.map((line) => " ".repeat(side + 3) + line)].join("\n");
}
