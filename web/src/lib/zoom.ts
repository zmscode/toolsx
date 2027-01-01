// `⌘+`, `⌘-` and `⌘0` change the size of the text in the terminal, the reader
// and the editor. The desktop around them keeps its size.

const STEPS = [0.75, 0.85, 1, 1.15, 1.3, 1.5, 1.75];
const KEY = "docs:zoom";

let at = STEPS.indexOf(Number(localStorage.getItem(KEY) ?? 1));
if (at < 0) at = STEPS.indexOf(1);

export const zoom = () => STEPS[at];

function apply() {
	document.documentElement.style.setProperty("--zoom", String(zoom()));
	dispatchEvent(new Event("zoomchange"));
}

/** Takes the keys of the browser's zoom. Returns the way to give them back. */
export function zoomKeys() {
	const key = (event: KeyboardEvent) => {
		if (!(event.metaKey || event.ctrlKey) || event.altKey) return;
		const step = { "=": 1, "+": 1, "-": -1, "0": 0 }[event.key];
		if (step === undefined) return;
		event.preventDefault();
		event.stopPropagation();
		at = step ? Math.max(0, Math.min(STEPS.length - 1, at + step)) : STEPS.indexOf(1);
		localStorage.setItem(KEY, String(zoom()));
		apply();
	};
	apply();
	addEventListener("keydown", key, true);
	return () => removeEventListener("keydown", key, true);
}
