// Find in the page, as `/` in a pager. The browser paints the matches without a
// change to the page.

const MATCHES_MAX = 2000;

export function find(query: string): Range[] {
	const word = query.toLowerCase();
	const found: Range[] = [];
	const walk = document.createTreeWalker(document.querySelector("main")!, NodeFilter.SHOW_TEXT);
	while (word && found.length < MATCHES_MAX) {
		const node = walk.nextNode();
		if (!node) break;
		const text = node.textContent!.toLowerCase();
		if (!node.parentElement!.getClientRects().length) continue;
		for (let at = text.indexOf(word); at >= 0; at = text.indexOf(word, at + word.length)) {
			const range = new Range();
			range.setStart(node, at);
			range.setEnd(node, at + word.length);
			found.push(range);
		}
	}
	CSS.highlights?.set("find", new Highlight(...found));
	return found;
}

export function show(range: Range) {
	CSS.highlights?.set("here", new Highlight(range));
	scrollTo({ top: range.getBoundingClientRect().top + scrollY - innerHeight / 3 });
}

export function clear() {
	CSS.highlights?.delete("find");
	CSS.highlights?.delete("here");
}
