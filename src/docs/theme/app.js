// The sidebar and the theme picker, on the pages that Zig makes. It follows
// ~/Projects/zig-patterns/theme/app.js. Zig's own script fills the page.
"use strict";

const root = document.documentElement;

function el(tag, props, ...children) {
	const node = Object.assign(document.createElement(tag), props);
	node.append(...children);
	return node;
}

// Cookies are per host, so the theme carries over to zig-docs on its own port.
function savedTheme() {
	return (document.cookie.match(/(?:^|; )theme=([\w-]+)/) || [])[1] || "0x96f";
}

// The names and texts of the files in a tar archive.
function* tarFiles(bytes) {
	const decoder = new TextDecoder();
	const text = (start, length) =>
		decoder.decode(bytes.subarray(start, start + length)).split("\0")[0];
	for (let at = 0; at + 512 <= bytes.length && bytes[at] !== 0;) {
		const size = parseInt(text(at + 124, 12), 8) || 0;
		const prefix = text(at + 345, 155);
		const name = (prefix ? prefix + "/" : "") + text(at, 100);
		yield { name, source: () => text(at + 512, size) };
		at += 512 + Math.ceil(size / 512) * 512;
	}
}

// The public modules of the package: each `pub const x = @import` in its root file.
// The names of the files of the sources, such as `stdx/math/math.zig`.
const files = new Set();

async function modules() {
	const bytes = new Uint8Array(await (await fetch("/sources.tar")).arrayBuffer());
	const found = [];
	for (const file of tarFiles(bytes)) {
		files.add(file.name);
		const [package_, base, ...rest] = file.name.split("/");
		if (package_ === "std" || rest.length > 0 || !base) continue;
		for (const [, name] of file
			.source()
			.matchAll(/^pub const (\w+) = @import\("[^"]+\.zig"\)/gm)) {
			found.push({ name, href: `#${package_}.${name}` });
		}
	}
	return found.sort((a, b) => a.name.localeCompare(b.name));
}

// What Zig's own code knows about a declaration. Its script loads the program
// that answers, so these work only after the first page shows.
const zig = () => window.wasm.instance.exports;

function zigText(packed) {
	const bytes = new Uint8Array(
		zig().memory.buffer,
		Number(packed & 0xffffffffn),
		Number(packed >> 32n),
	);
	return new TextDecoder().decode(bytes);
}

// The index of a declaration, through each `const a = b`, and its category.
function resolve(path) {
	const bytes = new TextEncoder().encode(path);
	const at = zig().set_input_string(bytes.length);
	new Uint8Array(zig().memory.buffer, at, bytes.length).set(bytes);
	let index = zig().find_decl();
	if (index === -1) return null;
	let category = zig().categorize_decl(index, 0);
	for (let hops = 0; category === 7 && hops < 8; hops++) {
		index = zig().get_aliasee();
		category = zig().categorize_decl(index, 0);
	}
	return { index, category };
}

// The first sentence of a doc comment.
function summaryOf(index) {
	const page = new DOMParser().parseFromString(
		zigText(zig().decl_docs_html(index, true)),
		"text/html",
	);
	const text = page.body.textContent.trim().replace(/\s+/g, " ");
	return text.split(/(?<=\.) /)[0];
}

// The groups of a module in the sidebar, by the category numbers of Zig.
const GROUPS = [
	["Functions", [3]],
	["Types", [0, 1, 5, 8, 9, 10]],
	["Constants", [2, 4, 6]],
];

function membersOf({ index, category }) {
	// A type function keeps its members in the type that it returns.
	const packed =
		category === 10
			? zig().type_fn_members(index, false)
			: zig().namespace_members(index, false);
	const list = new Uint32Array(
		zig().memory.buffer,
		Number(packed & 0xffffffffn),
		Number(packed >> 32n),
	).slice();
	return Array.from(list, (member) => {
		const name = zigText(zig().decl_name(member));
		const path = zigText(zig().decl_fqn(member));
		return { name, path, found: resolve(path) };
	})
		.filter((member) => member.found)
		.sort((a, b) => a.name.localeCompare(b.name));
}

// Zig names a declaration by its file, such as `stdx.math.math.bisect`. These are
// the file names of the modules, and the names that a program uses for them.
const publicNames = new Map();

function publicName(name) {
	for (const [file, module] of publicNames) {
		if (name === file || name.startsWith(file + ".")) return module + name.slice(file.length);
	}
	return name;
}

// An icon of Phosphor. The font and its classes come from phosphor.css.
function icon(name, className = "") {
	return el("i", { className: `ph ph-${name} ${className}`.trim(), ariaHidden: "true" });
}

// The icon of a module of stdx. A module of a different package gets a cube.
const MODULE_ICONS = {
	config: "gear",
	debug: "warning-circle",
	flags: "terminal",
	fmt: "textbox",
	log: "file-text",
	math: "math-operations",
	mem: "memory",
	shell: "terminal-window",
	simd: "cpu",
	sort: "arrows-down-up",
	testing: "flask",
	time: "clock",
	Uuid: "fingerprint",
	zon: "brackets-curly",
};
const GROUP_ICONS = { Functions: "function", Types: "cube", Constants: "lock-simple" };

function memberGroups(members, module) {
	return GROUPS.flatMap(([title, categories]) => {
		const items = members.filter((member) => categories.includes(member.found.category));
		if (items.length === 0) return [];
		const rows = items.map((member) => {
			const link = el("a", { href: `#${module}.${member.name}`, textContent: member.name });
			link.dataset.decl = member.found.index;
			link.title = summaryOf(member.found.index);
			return el("li", {}, link);
		});
		const label = `${title} · ${items.length}`;
		const heading = el(
			"summary",
			{},
			icon("caret-right", "caret"),
			icon(GROUP_ICONS[title]),
			label,
		);
		return [el("details", { className: "group" }, heading, el("ul", {}, ...rows))];
	});
}

// One module: a row with its name, and its declarations when open.
function moduleItem({ name, href }) {
	const found = resolve(href.slice(1));
	const link = el("a", { href, textContent: name });
	link.title = found ? summaryOf(found.index) : "";
	const caret = icon("caret-right", "caret");
	const row = el("summary", {}, icon(MODULE_ICONS[name] ?? "cube", "kind"), link, caret);
	const item = el("details", { className: "module" }, row);
	// The arrow opens and closes the list. The rest of the row also shows the page.
	row.addEventListener("click", (event) => {
		if (event.target === caret || event.target === link) return;
		event.preventDefault();
		item.open = true;
		link.click();
	});
	if (found) {
		const file = zigText(zig().decl_fqn(found.index));
		publicNames.set(file, href.slice(1));
		overviews.set(href.slice(1), file.split(".")[1]);
		item.append(...memberGroups(membersOf(found), href.slice(1)));
	}
	return el("li", {}, item);
}

// Marks the page in the sidebar, and opens its module.
function markActive(list) {
	const page = publicName(location.hash.slice(1).split("?")[0]);
	const declared = page && !page.startsWith("src/") ? String(resolve(page)?.index) : null;
	for (const link of list.querySelectorAll("a")) {
		const href = link.getAttribute("href");
		const inside = "#" + page === href || ("#" + page).startsWith(href + ".");
		const isModule = link.parentElement.tagName === "SUMMARY";
		const here = isModule ? inside : link.dataset.decl === declared;
		link.classList.toggle("active", here);
		if (isModule && inside) link.closest("details").open = true;
		// A group stays closed, unless the page is one of its names.
		if (!isModule && here) link.closest("details.group").open = true;
	}
}

// The source below a page is long, so it starts closed. The source view is open.
function foldSource() {
	const source = document.getElementById("sectSource");
	const title = source.querySelector("h2");
	const set = (open) => {
		source.classList.toggle("open", open);
		title.setAttribute("aria-expanded", String(open));
	};
	title.tabIndex = 0;
	title.setAttribute("role", "button");
	title.addEventListener("click", () => set(!source.classList.contains("open")));
	title.addEventListener("keydown", (event) => {
		if (event.key === "Enter" || event.key === " ") title.click();
	});
	const reset = () => set(location.hash.startsWith("#src/"));
	addEventListener("hashchange", reset);
	reset();
}

// Zig colours the signatures and the source view, but not the code in a doc
// comment. This does that, as ~/Projects/zig-docs/theme/highlight.js does.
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

function tokenKind([, comment, string, number, error, word], next, previous) {
	if (comment) return "comment";
	if (string) return "str";
	if (number) return "number";
	if (error) return "err";
	if (word.startsWith("@")) return "builtin";
	if (KEYWORDS.has(word)) return "kw";
	if (/^(null|true|false|undefined)$/.test(word)) return "null";
	if (TYPES.test(word)) return "type";
	if (next === "(") return "fn";
	return previous === "." ? "member" : "";
}

function highlight(block) {
	const code = block.textContent;
	const out = document.createDocumentFragment();
	let last = 0;
	for (const match of code.matchAll(TOKEN)) {
		const end = match.index + match[0].length;
		const kind = tokenKind(match, code[end], code[match.index - 1]);
		if (!kind) continue;
		const span = el("span", { className: `tok-${kind}`, textContent: match[0] });
		out.append(code.slice(last, match.index), span);
		last = end;
	}
	out.append(code.slice(last));
	block.replaceChildren(out);
}

// Code with no colour has no child elements. A link or a coloured block has some.
// Inline code gets colour too. A `bash` block is not Zig.
function highlightDocs() {
	const areas =
		"#tldDocs, #errorCauses, .fieldDocs, #listFns, #listFnErrors, #listParams, #listFields";
	for (const code of document.querySelectorAll(`:is(${areas}) code`)) {
		if (done.has(code) || code.firstElementChild || /language-(?!zig)/.test(code.className))
			continue;
		done.add(code);
		highlight(code);
	}
}
// A block with no token stays plain text, so remember it, or the observer loops.
const done = new WeakSet();

// Zig lists the names of the errors, and the doc comment tells their causes. This
// moves that list of the comment to the "Errors" part, so it shows one time.
function moveErrors(causes) {
	const section = document.getElementById("sectFnErrors");
	if (causes.dataset.page !== location.hash) {
		causes.replaceChildren();
		causes.dataset.page = location.hash;
		section.classList.remove("described", "empty");
	}
	const title = [...document.querySelectorAll("#tldDocs > p")].find(
		(p) => p.textContent.trim() === "Errors:",
	);
	const list = title?.nextElementSibling;
	if (list?.tagName === "UL") {
		causes.replaceChildren(list);
		title.remove();
		section.classList.remove("hidden");
	}
	const names = [...document.querySelectorAll("#listFnErrors dt")];
	const anyError = !document.getElementById("fnErrorsAnyError").classList.contains("hidden");
	// Keep the names of Zig if the comment leaves one out.
	const all = names.every((name) => causes.textContent.includes(name.textContent.trim()));
	section.classList.toggle("described", causes.childElementCount > 0 && all);
	// Zig shows the part for some functions that return no error.
	section.classList.toggle("empty", causes.childElementCount === 0 && !names.length && !anyError);
}

// The overview of a module is a Markdown file beside its sources. This shows it
// in place of the short comment of the root file.
const overviews = new Map(); // public name of a module -> its directory
const texts = new Map(); // directory -> promise of the text, or null

async function showOverview() {
	const box = document.getElementById("overview");
	const section = box.parentElement;
	const page = publicName(location.hash.slice(1));
	const directory = overviews.get(page);
	if (directory && !texts.has(directory)) {
		const get = fetch(`/overview/${directory}.md`);
		texts.set(
			directory,
			get.then((answer) => (answer.ok ? answer.text() : null)),
		);
	}
	const text = directory ? await texts.get(directory) : null;
	// The reader can go to a different page during the wait.
	if (publicName(location.hash.slice(1)) !== page) return;
	section.classList.toggle("has-overview", Boolean(text));
	box.replaceChildren(...(text ? markdown(text, page) : []));
}

// The inline parts of a line. A name of the module becomes a link to it.
function inline(line, module) {
	return line.split(/(`[^`]+`|\[[^\]]+\]\((?:#|https?:)[^)\s]*\))/).map((part) => {
		const link = part.match(/^\[([^\]]+)\]\(([^)]+)\)$/);
		if (link) return el("a", { href: link[2], textContent: link[1] });
		if (part.length < 3 || !part.startsWith("`")) return part;
		const code = el("code", {});
		const name = part.slice(1, -1);
		if (/^\w+$/.test(name) && resolve(`${module}.${name}`)) {
			code.append(el("a", { href: `#${module}.${name}`, textContent: name }));
		} else {
			code.textContent = name;
		}
		return code;
	});
}

// The Markdown that an overview uses: headings, paragraphs, lists and code blocks.
function markdown(text, module) {
	const blocks = [];
	const lines = text.split("\n");
	const starts = /^(```|#{1,3} |- |$)/;
	for (let at = 0; at < lines.length; at += 1) {
		const line = lines[at];
		const heading = line.match(/^(#{1,3}) (.*)/);
		if (line.startsWith("```")) {
			const code = [];
			while (++at < lines.length && !lines[at].startsWith("```")) code.push(lines[at]);
			const block = el("code", { textContent: code.join("\n") });
			if (line === "```zig") highlight(block);
			blocks.push(el("pre", {}, block));
		} else if (heading) {
			// The page has its title already, so the first level is not shown.
			if (heading[1].length > 1) {
				blocks.push(el(`h${heading[1].length}`, {}, ...inline(heading[2], module)));
			}
		} else if (line.startsWith("- ")) {
			const items = [line.slice(2)];
			while (/^(- |  )/.test(lines[at + 1] ?? "")) {
				const next = lines[++at];
				if (next.startsWith("- ")) items.push(next.slice(2));
				else items[items.length - 1] += ` ${next.trim()}`;
			}
			blocks.push(
				el("ul", {}, ...items.map((item) => el("li", {}, ...inline(item, module)))),
			);
		} else if (line !== "") {
			const words = [line];
			while (at + 1 < lines.length && !starts.test(lines[at + 1])) words.push(lines[++at]);
			blocks.push(el("p", {}, ...inline(words.join(" "), module)));
		}
	}
	return cards(blocks);
}

// The icon of a card, by its title.
const CARD_ICONS = {
	Calculations: "math-operations",
	Measurements: "list-magnifying-glass",
	Graphics: "cube",
};

// A `###` heading and its list under "What is in it" become one card. The card
// shows the names, and each name has the text of its line as a tooltip.
function cards(blocks) {
	const out = [];
	let grid = null;
	let inside = false;
	for (let at = 0; at < blocks.length; at += 1) {
		const block = blocks[at];
		if (block.tagName === "H2") {
			inside = block.textContent === "What is in it";
			grid = null;
		}
		if (!inside || block.tagName !== "H3" || blocks[at + 1]?.tagName !== "UL") {
			out.push(block);
			continue;
		}
		if (!grid) out.push((grid = el("div", { className: "cards" })));
		const names = [...blocks[at + 1].children].flatMap((item) =>
			[...item.querySelectorAll("code")].map((code) => {
				code.title = item.textContent;
				return code;
			}),
		);
		block.prepend(icon(CARD_ICONS[block.textContent] ?? "squares-four"));
		const body = el("div", { className: "names" }, ...names);
		grid.append(el("div", { className: "card" }, block, body));
		at += 1;
	}
	return out;
}

// The path at the top has one part for each file, so the root file of a module
// gives the module two times: `stdx.math.math`. This hides the second one.
function shortenPath(list) {
	let previous;
	for (const item of list.children) {
		const name = publicName(item.querySelector("a").getAttribute("href").slice(1));
		item.hidden = name === previous;
		previous = name;
	}
}

// Zig puts a signature of many lines on one line, and keeps the comma after the
// last parameter and the space after `(`. This removes both from the page.
function tidySignature(element) {
	const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT);
	const nodes = [];
	while (walker.nextNode()) nodes.push(walker.currentNode);
	const text = nodes.map((node) => node.data).join("");
	const extra = new Set();
	for (const match of text.matchAll(/(?<=\()\s+|,\s*(?=\))/g)) {
		for (let at = 0; at < match[0].length; at += 1) extra.add(match.index + at);
	}
	if (extra.size === 0) return;
	let start = 0;
	for (const node of nodes) {
		const characters = node.data.split("");
		node.data = characters.filter((_, at) => !extra.has(start + at)).join("");
		start += characters.length;
	}
}

// A list of the themes, which shows as one icon.
function themePicker() {
	const themes = [
		"0x96f",
		"gruvbox",
		"catppuccin-mocha",
		"catppuccin-macchiato",
		"catppuccin-frappe",
		"dracula",
		"tokyo-night",
		"nord",
		"everforest",
		"monokai-pro",
		"ayu-mirage",
	];
	const options = themes.map((name) => el("option", { value: name, textContent: name }));
	const picker = el("select", { id: "themePicker", ariaLabel: "Theme" }, ...options);
	picker.value = root.dataset.theme;
	picker.addEventListener("change", () => {
		root.dataset.theme = picker.value;
		document.cookie = `theme=${picker.value}; path=/; max-age=31536000; SameSite=Lax`;
	});
	return el("span", { className: "iconButton theme", title: "Theme" }, icon("palette"), picker);
}

// The bar at the top: the name of the package, the search field and the buttons.
function topBar() {
	const search = document.getElementById("search");
	search.placeholder = "Search functions, types and modules";
	const brand = el(
		"a",
		{ id: "brand", href: "#" },
		icon("package"),
		el("span", { className: "home", textContent: "docs" }),
	);
	const box = el(
		"label",
		{ id: "searchBox" },
		icon("magnifying-glass"),
		search,
		el("kbd", { textContent: "S" }),
	);
	return el("header", { id: "topbar" }, brand, box, themePicker(), closeButton());
}

function gripBar() {
	const grip = el("div", { id: "grip", title: "Drag to resize" });
	grip.addEventListener("pointerdown", (down) => {
		grip.setPointerCapture(down.pointerId);
		const move = (event) =>
			root.style.setProperty("--side", `${Math.max(180, event.clientX)}px`);
		grip.addEventListener("pointermove", move);
		grip.addEventListener("pointerup", () => grip.removeEventListener("pointermove", move), {
			once: true,
		});
	});
	return grip;
}

// The Back and Forward of the browser, for a window that does not show them. A
// button is off only where the browser can tell that there is no page.
function arrows() {
	const back = el("button", { className: "iconButton", title: "Back", ariaLabel: "Back" });
	const forward = el("button", {
		className: "iconButton",
		title: "Forward",
		ariaLabel: "Forward",
	});
	back.append(icon("arrow-left"));
	forward.append(icon("arrow-right"));
	back.addEventListener("click", () => history.back());
	forward.addEventListener("click", () => history.forward());
	const update = () => {
		back.disabled = window.navigation?.canGoBack === false;
		forward.disabled = window.navigation?.canGoForward === false;
	};
	window.navigation?.addEventListener("currententrychange", update);
	addEventListener("pageshow", update);
	update();
	return el("div", { id: "arrows" }, back, forward);
}

// The close button stops the server of `toolsx docs`, then closes the tab. A
// browser can refuse to close a tab that a script did not open, so the page then
// says that the reader can close it.
function closeButton() {
	const button = el(
		"button",
		{ id: "close", className: "iconButton", title: "Stop the server and close" },
		icon("x"),
	);
	button.ariaLabel = button.title;
	button.addEventListener("click", async () => {
		const headers = { "x-stdx-docs": "quit" };
		const answer = await fetch("/quit", { method: "POST", headers }).catch(() => null);
		window.close();
		const text = answer?.ok
			? "The docs server stopped. You can close this tab."
			: "The docs server does not answer. You can close this tab.";
		document.body.replaceChildren(el("p", { id: "stopped", textContent: text }));
	});
	return button;
}

// The kind of a page, by the category number of Zig.
function kindOf(page) {
	if (overviews.has(page)) return ["module", "package"];
	const category = resolve(page)?.category;
	if (category === 3) return ["function", "function"];
	const group = GROUPS.find(([, categories]) => categories.includes(category));
	if (!group) return ["namespace", "package"];
	return group[0] === "Types" ? ["type", "cube"] : ["constant", "lock-simple"];
}

// The file and line of the declaration, such as `math.zig:870`.
function sourcePlace() {
	// The path at the top has the names of the files, also for a re-export.
	const link = document.getElementById("listNav").lastElementChild?.querySelector("a");
	const parts = (link?.getAttribute("href") ?? "").slice(1).split(".");
	// Zig keeps the numbers of the last page that had its source.
	const hidden = document.getElementById("sectSource").classList.contains("hidden");
	const numbers = document.getElementById("sourceLineNumbers").textContent;
	const line = hidden ? null : numbers.match(/\d+/)?.[0];
	for (let end = parts.length; end > 1; end -= 1) {
		if (!files.has(`${parts.slice(0, end).join("/")}.zig`)) continue;
		return `${parts[end - 1]}.zig${line ? `:${line}` : ""}`;
	}
	return "source";
}

function setText(node, text) {
	if (node.textContent !== text) node.textContent = text;
}

// The name, the kind and the source link of the page. Zig writes the heading
// again after each change of page.
function layoutHeading(page) {
	const heading = document.getElementById("hdrName");
	const [name, source, chip] = heading.children;
	const [kind, kindIcon] = kindOf(page);
	// A declaration of a module shows its short name, and the path shows the rest.
	const short = kind === "module" ? page : page.split(".").slice(2).join(".") || page;
	setText(name, short);
	setText(source, sourcePlace());
	const signature = document.getElementById("fnProto");
	const text = signature.textContent.trim();
	const hidden = signature.classList.contains("hidden");
	const isPrivate = !hidden && text !== "" && !/^(pub|Copy)\b/.test(text);
	const label = isPrivate ? `private ${kind}` : kind;
	if (chip.dataset.label === label) return;
	chip.dataset.label = label;
	chip.replaceChildren(icon(isPrivate ? "lock-simple" : kindIcon), label);
}

// The first paragraph of a doc comment goes above the signature.
function layoutSummary(docs) {
	const summary = document.getElementById("summary");
	const overview = document.querySelector("section").classList.contains("has-overview");
	// An overview starts with the same sentence.
	if (!overview && docs.querySelector(":scope > .taken")) return;
	const first = docs.firstElementChild;
	const usable = !overview && !docs.classList.contains("hidden") && first?.tagName === "P";
	if (!usable) {
		if (summary.childElementCount) summary.replaceChildren();
		return;
	}
	summary.replaceChildren(first);
	docs.prepend(el("span", { className: "taken", hidden: true }));
}

// The button that copies a block of code.
function copyButton(block) {
	const button = el("button", { className: "copy iconButton", title: "Copy" }, icon("copy"));
	button.ariaLabel = "Copy";
	button.addEventListener("click", async () => {
		await navigator.clipboard.writeText(block.querySelector("code").textContent);
		button.replaceChildren(icon("check"));
		setTimeout(() => button.replaceChildren(icon("copy")), 1500);
	});
	return button;
}

const HEADING_ICONS = {
	Parameters: "textbox",
	Example: "code",
	"Example Usage": "code",
	Errors: "warning-circle",
	"When to use it": "question",
	"What is in it": "book-open",
	Design: "cpu",
	Limits: "shield-check",
	"Source Code": "file-code",
};

// The list at the right side. It has one entry for each part that shows.
function layoutContents() {
	const parts = [];
	const signature = document.getElementById("fnProto");
	if (signature.offsetParent) parts.push(["Signature", "code", signature]);
	if (document.querySelector("section").classList.contains("has-overview")) {
		parts.push(["Overview", "list", document.getElementById("hdrName")]);
	}
	const headings = [...document.querySelectorAll("section h2")]
		.filter((heading) => heading.offsetParent)
		.sort((a, b) => a.getBoundingClientRect().top - b.getBoundingClientRect().top);
	for (const heading of headings) {
		const text = heading.textContent.trim();
		const label = text === "Source Code" ? "Source" : text;
		parts.push([label, HEADING_ICONS[text] ?? "list", heading]);
	}
	const contents = document.getElementById("contents");
	contents.targets = parts.map(([, , target]) => target);
	const key = parts.map(([label]) => label).join("|");
	if (contents.dataset.key !== key) {
		contents.dataset.key = key;
		const entries = parts.map(([label, name], index) => {
			const entry = el("button", {}, icon(name), label);
			entry.addEventListener("click", () =>
				contents.targets[index].scrollIntoView({ behavior: "smooth", block: "start" }),
			);
			return entry;
		});
		const title = el("div", {}, icon("list"), "On this page");
		contents.replaceChildren(...(parts.length > 1 ? [title, ...entries] : []));
	}
	markContents();
}

// Marks the entry of the part that is at the top of the window.
function markContents() {
	const contents = document.getElementById("contents");
	const passed = (contents.targets ?? []).filter((t) => t.getBoundingClientRect().top < 120);
	const current = Math.max(0, passed.length - 1);
	[...contents.querySelectorAll("button")].forEach((entry, index) =>
		entry.classList.toggle("here", index === current),
	);
}

// Arranges the parts of the page that Zig wrote. It runs after each change, so
// each step does nothing when the page is correct already.
function layout() {
	const address = location.hash.slice(1).split("?")[0];
	const isDeclaration = address && !address.startsWith("src/");
	const docs = document.getElementById("tldDocs");
	layoutSummary(docs);
	if (isDeclaration && resolve(publicName(address))) {
		layoutHeading(publicName(address));
	}
	const isFunction = !document.getElementById("fnProto").classList.contains("hidden");
	const code = docs.querySelector(":scope > pre");
	if (isFunction && code && !docs.querySelector(":scope > h2.example")) {
		code.before(el("h2", { className: "example", textContent: "Example" }));
	}
	for (const heading of document.querySelectorAll("section h2")) {
		const name = HEADING_ICONS[heading.textContent.trim()];
		if (name && !heading.querySelector(":scope > .ph")) heading.prepend(icon(name));
	}
	for (const block of document.querySelectorAll("#fnProto pre, #tldDocs pre, #overview pre")) {
		if (!block.querySelector(":scope > .copy")) block.append(copyButton(block));
	}
	layoutContents();
}

let pending = false;
function scheduleLayout() {
	if (pending) return;
	pending = true;
	setTimeout(() => {
		pending = false;
		layout();
	});
}

root.dataset.theme = savedTheme();
const list = el("ul", {});
const sidebar = el("div", { id: "sidebar" }, list);
document.body.prepend(topBar(), sidebar, gripBar());
document.body.append(el("aside", { id: "contents" }));
document.getElementById("hdrName").append(el("span", { className: "chip" }));
document.getElementById("hdrName").after(el("div", { id: "summary" }));
document.getElementById("navWrap").prepend(arrows());
new MutationObserver(highlightDocs).observe(document.querySelector("section"), {
	childList: true,
	subtree: true,
});
const causes = el("div", { id: "errorCauses" });
document.querySelector("#sectFnErrors > h2").after(causes);
new MutationObserver(() => moveErrors(causes)).observe(document.querySelector("section"), {
	childList: true,
	subtree: true,
});
document.getElementById("tldDocs").before(el("div", { id: "overview" }));
addEventListener("hashchange", showOverview);
const signature = document.getElementById("fnProto");
new MutationObserver(() => {
	tidySignature(signature);
}).observe(signature, {
	childList: true,
	subtree: true,
	attributes: true,
	attributeFilter: ["class"],
});
const path = document.getElementById("listNav");
new MutationObserver(() => shortenPath(path)).observe(path, {
	childList: true,
	subtree: true,
	attributes: true,
	attributeFilter: ["href"],
});
new MutationObserver(scheduleLayout).observe(document.querySelector("section"), {
	childList: true,
	characterData: true,
	subtree: true,
	attributes: true,
	attributeFilter: ["class"],
});
addEventListener("scroll", markContents, { passive: true });
addEventListener("hashchange", () => markActive(list));
foldSource();

// Zig hides its "Loading" line when it has read the source.
const shown = new Promise((done) => {
	const status = document.getElementById("status");
	const check = () => (status.classList.contains("hidden") ? done() : setTimeout(check, 100));
	check();
});
Promise.all([modules(), shown]).then(([found]) => {
	list.append(...found.map(moduleItem));
	// The title has the name of the package, such as `stdx.docs`.
	const name = found[0]?.href.slice(1).split(".")[0];
	if (name) document.querySelector("#brand .home").textContent = `${name}.docs`;
	markActive(list);
	showOverview();
	scheduleLayout();
	shortenPath(document.getElementById("listNav"));
});
