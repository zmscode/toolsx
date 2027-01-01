// The colours of the terminal, from the theme of the page.

import type { ITheme } from "@xterm/xterm";

/** The theme `0x96f` of Ghostty, and the segments of the reader's prompt. */
const OWN: ITheme = {
	// Clear, but with the colour of the window: WebGL draws underlined cells with it.
	background: "#26242700",
	foreground: "#fcfcfa",
	cursor: "#fcfcfa",
	cursorAccent: "#262427",
	selectionBackground: "#fcfcfa40",
	black: "#262427",
	red: "#ff666d",
	green: "#b3e03a",
	yellow: "#ffc739",
	blue: "#00cde8",
	magenta: "#a392e8",
	cyan: "#9deaf6",
	white: "#fcfcfa",
	brightBlack: "#8a888b",
	brightRed: "#ff7e83",
	brightGreen: "#bee55e",
	brightYellow: "#ffd05e",
	brightBlue: "#1bd5eb",
	brightMagenta: "#b0a3eb",
	brightCyan: "#acedf8",
	brightWhite: "#fcfcfa",
	extendedAnsi: ["#fc9d6f", "#ffca58", "#bcdf59", "#49cae4", "#3a363a", "#322e32", "#262427"],
};

const canvas = document.createElement("canvas").getContext("2d", { willReadFrequently: true })!;

/** A colour of the page as `#rrggbb`, which the terminal can read. */
function colour(name: string) {
	canvas.fillStyle = getComputedStyle(document.documentElement).getPropertyValue(name).trim();
	canvas.fillRect(0, 0, 1, 1);
	const [r, g, b] = canvas.getImageData(0, 0, 1, 1).data;
	return `#${[r, g, b].map((each) => each.toString(16).padStart(2, "0")).join("")}`;
}

export function theme(): ITheme {
	if (document.documentElement.dataset.theme === "0x96f") return OWN;
	const ink = colour("--ink");
	const [kw, fn, accent, type, num] = ["--kw", "--fn", "--accent", "--type", "--num"].map(colour);
	const hover = colour("--hover");
	return {
		background: `${colour("--canvas")}00`,
		foreground: ink,
		cursor: ink,
		cursorAccent: colour("--canvas"),
		selectionBackground: `${ink}40`,
		black: colour("--canvas"),
		red: kw,
		green: fn,
		yellow: accent,
		blue: type,
		magenta: num,
		cyan: type,
		white: ink,
		brightBlack: colour("--comment"),
		brightWhite: ink,
		extendedAnsi: [kw, accent, fn, type, hover, hover, colour("--canvas")],
	};
}
