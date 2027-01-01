// A click on the name of a type shows it beside the page. A click with a key, such
// as `⌘`, and a link with `data-go`, go to the page as usual.

import { useEffect, useState } from "react";
import type { Model } from "./model";
import { place } from "./place";

export function usePeek(model: Model, page: string) {
	const [stack, setStack] = useState<string[]>([]);
	useEffect(() => setStack([]), [page]);

	const click = (event: React.MouseEvent) => {
		const anchor = (event.target as HTMLElement).closest("a");
		const plain =
			!(event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) &&
			event.button === 0;
		if (!anchor || !plain) return;
		if (anchor.hasAttribute("data-go")) return setStack([]);
		const path = decodeURIComponent(anchor.getAttribute("href")?.slice(1) ?? "");
		// A link of Zig names the file of a declaration, not its public name.
		const found = place(model, path);
		const item = model.byPath.get(found.target ?? found.page);
		if (item?.kind !== "type" || item.path === page) return;
		event.preventDefault();
		setStack((old) => (old[old.length - 1] === item.path ? old : [...old, item.path]));
	};

	return {
		stack,
		click,
		back: () => setStack((old) => old.slice(0, -1)),
		close: () => setStack([]),
	};
}
