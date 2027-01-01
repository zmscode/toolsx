// The history search of atuin, on the other screen of the terminal. The newest
// command is at the bottom, next to the search box.

import { ago, matches, past } from "../lib/past";
import * as a from "./ansi";

export type Search = { query: string; at: number };

export const picked = ({ query, at }: Search) => matches(query)[at]?.line ?? query;

export function draw({ query, at }: Search, columns: number, rows: number) {
	const found = matches(query);
	const shown = Math.max(1, rows - 5);
	const first = Math.max(0, at - shown + 1);
	const head = `${a.bold(" Atuin")}  ${a.grey("<esc>: exit, <tab>: edit, <enter>: run")}`;
	const count = a.grey(`history count: ${past().length} `);
	const list = found.slice(first, first + shown).map((item, index) => {
		const selected = first + index === at;
		const text = a.cut(item.line, columns - 18);
		const marker = selected ? a.red(" ▶ ") : "   ";
		const when = a.blue(`${ago(item.at)} ago`.padStart(8));
		return `${marker}${when}  ${selected ? a.bold(a.red(text)) : text}`;
	});
	const top = `╭─ ${found.length} found `;
	const room = (text: string) => Math.max(0, columns - a.width(text) - 1);
	const input = `│ [ GLOBAL ] ${query}`;
	const blank = Array<string>(Math.max(0, shown - list.length)).fill("");
	return [
		a.pad(head, columns - a.width(count)) + count,
		...blank,
		...list.reverse(),
		a.grey(`${top}${"─".repeat(room(top))}╮`),
		`${a.grey("│")} [ GLOBAL ] ${query}${" ".repeat(room(input))}${a.grey("│")}`,
		a.grey(`╰${"─".repeat(columns - 2)}╯`),
	]
		.map((each, row) => `\x1b[${row + 1};1H\x1b[2K${each}`)
		.join("")
		.concat(`\x1b[${shown + 3};${14 + query.length}H`);
}
