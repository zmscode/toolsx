// Zig colours the signatures and the source view, but not the code in a doc
// comment or an overview. This does that.

const KEYWORDS = new Set(
	(
		"addrspace align allowzero and anyframe anytype asm break callconv catch comptime const " +
		"continue defer else enum errdefer error export extern fn for if inline linksection " +
		"noalias noinline nosuspend opaque or orelse packed pub resume return struct suspend " +
		"switch test threadlocal try union unreachable var volatile while"
	).split(" "),
);
const TYPES =
	/^([iu]\d+|f16|f32|f64|f128|usize|isize|bool|void|type|noreturn|anyerror|comptime_int|[A-Z]\w*[a-z]\w*)$/;
const TOKEN =
	/(\/\/[^\n]*)|("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')|(\b\d[\w.]*\b)|(\berror\.\w+)|(@?[A-Za-z_]\w*)/g;

const escape = (text: string) =>
	text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

function kindOf(
	[, comment, string, number, error, word]: RegExpMatchArray,
	next: string,
	previous: string,
) {
	if (comment) return "comment";
	if (string) return "str";
	if (number) return "number";
	if (error) return "type";
	if (word.startsWith("@")) return "builtin";
	if (KEYWORDS.has(word)) return "kw";
	if (/^(null|true|false|undefined)$/.test(word)) return "null";
	if (TYPES.test(word)) return "type";
	if (next === "(") return "fn";
	return previous === "." ? "member" : "";
}

export function highlight(code: string): string {
	let out = "";
	let last = 0;
	for (const match of code.matchAll(TOKEN)) {
		const end = match.index + match[0].length;
		const kind = kindOf(match, code[end], code[match.index - 1]);
		if (!kind) continue;
		out += `${escape(code.slice(last, match.index))}<span class="tok-${kind}">${escape(match[0])}</span>`;
		last = end;
	}
	return out + escape(code.slice(last));
}

// A comment, a string, a flag, or the first word of a command.
const SHELL = /((?<![^\s])#[^\n]*)|("(?:\\.|[^"\\])*"|'[^']*')|((?<![^\s])--?[\w-]+)|(^[ \t]*[\w./-]+)/gm;
const SHELL_KINDS = ["comment", "str", "number", "fn"];

function shell(code: string): string {
	let out = "";
	let last = 0;
	for (const match of code.matchAll(SHELL)) {
		const kind = SHELL_KINDS[match.slice(1).findIndex(Boolean)];
		out += `${escape(code.slice(last, match.index))}<span class="tok-${kind}">${escape(match[0])}</span>`;
		last = match.index + match[0].length;
	}
	return out + escape(code.slice(last));
}

/** The HTML of a block in `language`. A block with no language is Zig. */
export function highlightAs(code: string, language = "zig"): string {
	// The colours of Zig also fit ZON and JSON.
	if (["zig", "zon", "json", "jsonc"].includes(language)) return highlight(code);
	return ["bash", "sh", "shell"].includes(language) ? shell(code) : escape(code);
}

export const languageOf = (className = "") => /language-([\w-]+)/.exec(className)?.[1];

/** Colours the code of a doc comment that Zig left plain. */
export function colourCode(body: HTMLElement) {
	for (const code of body.querySelectorAll("code")) {
		if (code.firstElementChild) continue;
		code.innerHTML = highlightAs(code.textContent!, languageOf(code.className));
	}
	return body.innerHTML;
}
