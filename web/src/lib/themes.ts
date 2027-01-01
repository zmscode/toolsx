export const THEMES = [
	"0x96f",
	"moss",
	"dark",
	"light",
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

/** Cookies are per host, so the theme carries over to other docs servers on their own ports. */
export function saveTheme(name: string) {
	document.documentElement.dataset.theme = name;
	dispatchEvent(new Event("themechange"));
	document.cookie = `docs-theme=${name}; path=/; max-age=31536000; SameSite=Lax`;
}
