// The parts of a module's `.md` file, so the reader can lay each one out.

/** A bullet. `names` is the code before its colon, or "" for a plain bullet. */
export type Row = { names: string; text: string };
export type Group = { id: string; title: string; rows: Row[]; rest: string };
export type Section = { id: string; title: string; body: string; intro: string; groups: Group[] };
export type Guide = { lead: string; sections: Section[] };

const slug = (title: string) =>
	title
		.toLowerCase()
		.replace(/[^a-z0-9]+/g, "-")
		.replace(/^-|-$/g, "");

// Names at the start of a bullet, such as "`A` and `B`: what they do."
const NAMED = /^((?:`[^`]+`(?:\s*,\s*|\s+and its \w+|\s+and\s+)?)+):\s+([\s\S]+)$/;

function row(item: string): Row {
	const line = item.trim().replace(/\n\s+/g, " ");
	const found = NAMED.exec(line);
	return found ? { names: found[1], text: found[2] } : { names: "", text: line };
}

/** A `###` heading, its list, and the text after the list. */
function group(part: string): Group {
	const [head, ...lines] = part.split("\n");
	const title = head.replace(/^### /, "").trim();
	const body = lines.join("\n").trim();
	const end = body.search(/\n\n(?![-\s])/);
	const list = end < 0 ? body : body.slice(0, end);
	const id = slug(title);
	if (!list.startsWith("- ")) return { id, title, rows: [], rest: body };
	const rows = list.split(/^- /m).slice(1).map(row);
	// A list of sentences is not a list of names, and stays as it is.
	if (rows.every((each) => !each.names)) return { id, title, rows: [], rest: body };
	return { id, title, rows, rest: end < 0 ? "" : body.slice(end).trim() };
}

export function guide(text: string): Guide {
	const [lead, ...parts] = text.replace(/^# .*\n/, "").split(/^(?=## )/m);
	const sections = parts.map((part) => {
		const [head, ...lines] = part.split("\n");
		const title = head.slice(3).trim();
		const body = lines.join("\n").trim();
		const groups = body.split(/^(?=### )/m);
		// A body that starts at a heading has no text before its first group.
		const intro = groups[0].startsWith("### ") ? "" : groups.shift()!;
		return {
			id: slug(title),
			title,
			body,
			intro: intro.trim(),
			groups: title === "What is in it" ? groups.map(group) : [],
		};
	});
	return { lead: lead.trim(), sections };
}
