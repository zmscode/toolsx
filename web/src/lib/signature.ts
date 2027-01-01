// Zig gives a signature with its lines joined, so a list of parameters that was on
// more than one line keeps its last comma. This writes the signature again.

import { highlight } from "./highlight";
import { parse } from "./model";

const WIDTH = 88;

/** The parts of the first `( )` of a signature: before it, each parameter, after it. */
function split(text: string) {
	const open = text.indexOf("(");
	const parameters: string[] = [];
	let depth = 0;
	let from = open + 1;
	for (let at = open; at >= 0 && at < text.length; at += 1) {
		if ("([{".includes(text[at])) depth += 1;
		if (")]}".includes(text[at])) depth -= 1;
		if (depth === 0 || (depth === 1 && text[at] === ",")) {
			const parameter = text.slice(from, at).trim();
			if (parameter) parameters.push(parameter);
			from = at + 1;
		}
		if (depth === 0) return { head: text.slice(0, open), parameters, tail: text.slice(at + 1) };
	}
	return null;
}

export function tidy(text: string): string {
	const flat = text.replace(/\s+/g, " ").trim();
	const found = split(flat);
	if (!found) return flat;
	const { head, parameters, tail } = found;
	const line = `${head}(${parameters.join(", ")})${tail}`;
	if (line.length <= WIDTH || parameters.length === 0) return line;
	return `${head}(\n${parameters.map((parameter) => `    ${parameter},\n`).join("")})${tail}`;
}

export const signatureHtml = (html: string) => highlight(tidy(parse(html).textContent ?? ""));
