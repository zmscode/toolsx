// Text for the terminal: colours, links and the comments of the sources.

import { parse } from "../lib/model";

export const ESC = "\x1b";
export const paint = (code: string) => (text: string) => `${ESC}[${code}m${text}${ESC}[0m`;

export const red = paint("31");
export const green = paint("32");
export const yellow = paint("33");
export const blue = paint("34");
export const magenta = paint("35");
export const cyan = paint("36");
export const grey = paint("90");
export const bold = paint("1");
export const underline = paint("4");

/** A link. `run:ls math` runs a command, and `page:stdx.fmt` opens a page. */
export const link = (text: string, uri: string) =>
	`${ESC}]8;;${uri}${ESC}\\${text}${ESC}]8;;${ESC}\\`;

const HIDDEN = /\x1b\[[\d;]*m|\x1b\]8;;[^\x1b]*\x1b\\/g;
export const width = (text: string) => [...text.replace(HIDDEN, "")].length;
export const pad = (text: string, size: number) => text + " ".repeat(Math.max(0, size - width(text)));
export const cut = (text: string, size: number) =>
	text.length > size ? `${text.slice(0, Math.max(0, size - 1))}…` : text;

/** Breaks a paragraph at its spaces. */
export function wrap(text: string, size: number, indent = "") {
	const lines: string[] = [];
	let line = "";
	for (const word of text.split(/\s+/).filter(Boolean)) {
		if (line && width(line) + 1 + width(word) > size - indent.length) {
			lines.push(indent + line);
			line = word;
		} else line = line ? `${line} ${word}` : word;
	}
	if (line) lines.push(indent + line);
	return lines.join("\n");
}

const TOKENS: Record<string, (text: string) => string> = {
	"tok-kw": red,
	"tok-str": yellow,
	"tok-number": magenta,
	"tok-fn": green,
	"tok-type": cyan,
	"tok-builtin": green,
	"tok-comment": grey,
};

function inline(node: Node): string {
	if (node.nodeType === Node.TEXT_NODE) return node.textContent ?? "";
	const element = node as Element;
	const text = [...element.childNodes].map(inline).join("");
	const token = TOKENS[element.classList?.[0] ?? ""];
	if (token) return token(text);
	const href = element.getAttribute?.("href");
	if (href?.startsWith("#")) return link(text, `page:${href.slice(1)}`);
	if (element.tagName === "CODE") return cyan(text);
	if (element.tagName === "STRONG" || element.tagName === "B") return bold(text);
	return text;
}

/** Code keeps its lines. The colours stop at the end of each one. */
export function code(html: string, indent = "  ") {
	const box = parse(html);
	return [...box.childNodes]
		.map(inline)
		.join("")
		.replace(/\n+$/, "")
		.split("\n")
		.map((line) => indent + line)
		.join("\n");
}

/** A comment: paragraphs, lists, tables and blocks of code. */
export function comment(html: string, size: number): string {
	const blocks: string[] = [];
	const walk = (element: Element) => {
		for (const child of element.children) {
			const tag = child.tagName;
			if (tag === "PRE") blocks.push(code(child.innerHTML, "    "));
			else if (tag === "P") blocks.push(wrap(inline(child), size));
			else if (/^H\d$/.test(tag)) blocks.push(bold(yellow(child.textContent ?? "")));
			else if (tag === "UL" || tag === "OL")
				blocks.push(
					[...child.children]
						.map((item) => `  • ${wrap(inline(item), size, "    ").trimStart()}`)
						.join("\n"),
				);
			else if (tag === "TABLE") {
				const rows = [...child.querySelectorAll("tr")].map((row) => [...row.children].map(inline));
				const wide = rows[0]?.map((_, at) => Math.max(...rows.map((row) => width(row[at] ?? ""))));
				blocks.push(
					rows.map((row) => `  ${row.map((cell, at) => pad(cell, wide[at] + 3)).join("")}`).join("\n"),
				);
			} else walk(child);
		}
	};
	walk(parse(html) as unknown as Element);
	return blocks.join("\n\n");
}
