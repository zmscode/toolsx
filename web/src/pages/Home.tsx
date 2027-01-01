// The first page is a desktop with one window on it: the terminal.

import { useEffect, useState } from "react";
import Dither from "../components/Dither";
import type { Model } from "../lib/model";
import { Terminal } from "../shell/Terminal";

// On this page `exit` has nowhere to go.
const stay = () => {};

/** The grey-violet of the theme's comments, which stays behind the window. */
const colour = () => getComputedStyle(document.documentElement).getPropertyValue("--comment").trim();

export function Home({ model }: { model: Model }) {
	const [wave, setWave] = useState(colour);
	useEffect(() => {
		const change = () => setWave(colour());
		addEventListener("themechange", change);
		return () => removeEventListener("themechange", change);
	}, []);
	return (
		<main className="desktop">
			{/* Clear behind the dots: with a colour there, faint dots round to none. */}
			<Dither
				className="!absolute inset-0 -z-10 opacity-20"
				waveColor={wave}
				backgroundColor="transparent"
				waveSpeed={0.02}
				enableMouseInteraction={false}
				clickRipple={false}
			/>
			<Terminal model={model} onExit={stay} />
		</main>
	);
}
