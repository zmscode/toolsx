// `help`, laid out as the `--help` of the reader's own fish functions.

import { type FishFunction, readEnv } from "../lib/env";
import { bold, cyan, green, grey, pad, red, wrap, yellow } from "./ansi";

/** The words of a fish line, without their quotes. */
function words(line: string) {
	const found = line.match(/'[^']*'|"(?:\\.|[^"\\])*"|\S+/g) ?? [];
	return found.map((word) =>
		word.startsWith("'") || word.startsWith('"')
			? word.slice(1, -1).replace(/\\([$"\\])/g, "$1")
			: word,
	);
}

export const fishFunction = (name: string) =>
	readEnv().functions.find((each) => each.name === name);

/** One line of what a function says about itself. */
export function about({ name, lines }: FishFunction) {
	for (const line of lines) {
		const all = words(line);
		if (all[0] === "__help_head") return all[3] ?? name;
	}
	const all = words(lines[0] ?? "");
	const at = all.indexOf("--description");
	return at < 0 ? "a function of your shell" : (all[at + 1] ?? "");
}

export const title = (name: string, text: string) => `${bold(green(name))} ${grey(`— ${text}`)}`;
export const section = (text: string) => `\n${bold(yellow(text))}`;

/** Two columns. The second one goes below when the screen is narrow. */
export function row(left: string, right: string, size: number, side = 24) {
	if (size < 60) return `  ${left}\n${wrap(right, size, "      ")}`;
	const [first, ...rest] = wrap(right, size - side - 3).split("\n");
	const head = `  ${pad(left, side)} ${first ?? ""}`;
	return [head, ...rest.map((line) => " ".repeat(side + 3) + line)].join("\n");
}

/** What the `__help_` lines of a function print. */
export function fishHelp(found: FishFunction, size: number) {
	const out = [title(found.name, about(found))];
	for (const line of found.lines) {
		const [call, first = "", second = "", third = ""] = words(line);
		if (call === "__help_sec") out.push(section(first));
		else if (call === "__help_ex") out.push(row(cyan(first), second, size, 30));
		else if (call === "__help_opt")
			out.push(row(red(first), third ? `${second} ${grey(`(${third})`)}` : second, size, 30));
		else if (call === "__help_txt") out.push(wrap(first, size, "  "));
	}
	return out.join("\n");
}
