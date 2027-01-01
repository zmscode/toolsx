// The menu of an old web page: each action is a word in brackets.

import { useEffect, useState } from "react";
import { quit } from "../lib/quit";
import { THEMES, saveTheme } from "../lib/themes";

function useTheme() {
	const [theme, setTheme] = useState(document.documentElement.dataset.theme);
	useEffect(() => {
		const read = () => setTheme(document.documentElement.dataset.theme);
		addEventListener("themechange", read);
		return () => removeEventListener("themechange", read);
	}, []);
	return theme;
}

const LINKS = [
	["index", "#~index"],
	["marks", "#~marks"],
	["history", "#~history"],
];

type Props = {
	name: string;
	onMenu: () => void;
	onSearch: () => void;
	onRandom: () => void;
	onTerminal: () => void;
};

export function Header({ name, onMenu, onSearch, onRandom, onTerminal }: Props) {
	const theme = useTheme();
	return (
		<header className="menu">
			<button className="word lg:hidden" onClick={onMenu}>
				modules
			</button>
			<a href="#" className="menu-name">
				{name}(3)
			</a>
			<button className="word" onClick={() => history.back()}>
				&lt; back
			</button>
			<button className="word hidden md:inline" onClick={() => history.forward()}>
				next &gt;
			</button>
			{LINKS.map(([label, href]) => (
				<a key={label} href={href} className="word hidden md:inline">
					{label}
				</a>
			))}
			<button className="word hidden md:inline" onClick={onRandom}>
				random
			</button>
			<button className="word" onClick={onTerminal} title="Terminal (`)">
				terminal
			</button>
			<button className="word" onClick={onSearch}>
				search ⌘K
			</button>
			<label className="theme ml-auto">
				theme:
				<select
					aria-label="Theme"
					value={theme}
					onChange={(event) => saveTheme(event.target.value)}
				>
					{THEMES.map((each) => (
						<option key={each}>{each}</option>
					))}
				</select>
			</label>
			<button className="word" onClick={quit} title="Stop the server and close">
				quit
			</button>
		</header>
	);
}
