// Text that comes in as a program decodes it: signs first, then its letters from
// left to right. A screen reader gets the text itself.

import { animate, useInView } from "motion/react";
import { useEffect, useRef, useState } from "react";
import { reduced } from "../lib/motion";

const SIGNS = "!<>-_/[]{}=+*^?#$%&01";

/** The text with signs for the letters that are not known yet. */
const noise = (text: string, known: number) =>
	Array.from(text, (each, at) =>
		at < known || each === " " || each === "." ? each : SIGNS[Math.floor(Math.random() * SIGNS.length)],
	).join("");

function Run({ text }: { text: string }) {
	const [shown, setShown] = useState(() => (reduced() ? text : noise(text, 0)));
	useEffect(() => {
		if (reduced()) return;
		const run = animate(0, text.length, {
			duration: Math.min(0.6, 0.2 + text.length * 0.025),
			ease: "linear",
			onUpdate: (known) => setShown(noise(text, known)),
			onComplete: () => setShown(text),
		});
		return () => run.stop();
	}, [text]);
	if (shown === text) return text;
	return (
		<>
			<span aria-hidden>{shown}</span>
			<span className="sr-only">{text}</span>
		</>
	);
}

export const Decode = ({ text }: { text: string }) => <Run key={text} text={text} />;

/** A heading that decodes when the reader scrolls to it. */
export function DecodedHeading({ text }: { text: string }) {
	const heading = useRef<HTMLHeadingElement>(null);
	const seen = useInView(heading, { once: true });
	return (
		<h2 ref={heading}>{seen || reduced() ? <Decode text={text} /> : <span className="invisible">{text}</span>}</h2>
	);
}
