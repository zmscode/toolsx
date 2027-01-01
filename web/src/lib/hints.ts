// A label on each link in view, as in `lynx` and `w3m`. The reader types a label
// to open its link.

const LETTERS = "asdfghjklqwertyuiopzxcvbnm";

function targets() {
	const seen = (node: Element) => {
		const box = node.getBoundingClientRect();
		if (!box.width || box.bottom < 0 || box.top > innerHeight) return false;
		const top = document.elementFromPoint(box.left + 2, box.top + box.height / 2);
		return top !== null && (node === top || node.contains(top));
	};
	return [...document.querySelectorAll<HTMLElement>("a[href], button")].filter(seen);
}

// Each label has the same length, so no label starts another one.
function labels(count: number) {
	if (count <= LETTERS.length) return [...LETTERS.slice(0, count)];
	return Array.from(
		{ length: count },
		(_, at) => LETTERS[Math.floor(at / LETTERS.length) % LETTERS.length] + LETTERS[at % LETTERS.length],
	);
}

/** Shows the labels, and takes the keys until a link opens or `Escape`. */
export function hints() {
	const links = targets();
	const names = labels(links.length);
	const marks = links.map((link, at) => {
		const box = link.getBoundingClientRect();
		const mark = document.createElement("span");
		mark.className = "hint";
		mark.textContent = names[at];
		mark.style.left = `${box.left}px`;
		mark.style.top = `${box.top}px`;
		document.body.append(mark);
		return mark;
	});
	let typed = "";
	const stop = () => {
		for (const mark of marks) mark.remove();
		removeEventListener("keydown", key, true);
		removeEventListener("scroll", stop);
		removeEventListener("hashchange", stop);
		removeEventListener("resize", stop);
	};
	const key = (event: KeyboardEvent) => {
		if (event.metaKey || event.ctrlKey) return;
		event.preventDefault();
		event.stopPropagation();
		typed += event.key.length === 1 ? event.key.toLowerCase() : " ";
		const at = names.indexOf(typed);
		if (at >= 0) links[at].click();
		if (at >= 0 || !names.some((name) => name.startsWith(typed))) return stop();
		marks.forEach((mark, i) => (mark.hidden = !names[i].startsWith(typed)));
	};
	addEventListener("keydown", key, true);
	addEventListener("scroll", stop);
	addEventListener("hashchange", stop);
	addEventListener("resize", stop);
}
