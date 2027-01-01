// The shared motion of the pages. CSS does the simple entries, in styles/motion.css.
// `motion` does what CSS cannot: exits, and a mark that moves between two places.

export const SPRING = { type: "spring", stiffness: 520, damping: 42 } as const;
export const QUICK = { duration: 0.18, ease: "easeOut" } as const;

/** The person asks the system for less motion. */
export const reduced = () => matchMedia("(prefers-reduced-motion: reduce)").matches;

/** Scrolls to a part of the page, and lights it for a moment. */
export function jump(element: Element, smooth = true) {
	element.scrollIntoView({ behavior: smooth && !reduced() ? "smooth" : "auto" });
	const part = element.closest(".card") ?? element;
	part.classList.remove("flash");
	// A read of the width starts the animation again on a second jump.
	void (part as HTMLElement).offsetWidth;
	part.classList.add("flash");
}

/** Runs a change of the whole page as a cross-fade, where the browser can. */
export function fade(change: () => void) {
	if (!document.startViewTransition || reduced()) change();
	else document.startViewTransition(change);
}
