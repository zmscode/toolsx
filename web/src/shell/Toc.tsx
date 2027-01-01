// "On this page", beside a wide window.

import { useEffect, useRef, useState } from "react";
import { KindIcon } from "../components/KindIcon";
import { jump } from "../lib/motion";
import type { Kind } from "../lib/zig";

function useHeadings(main: React.RefObject<HTMLElement | null>) {
	const [headings, setHeadings] = useState<HTMLElement[]>([]);
	useEffect(() => {
		const read = () => {
			// A theme can hide a heading.
			const found = [...main.current!.querySelectorAll<HTMLElement>("h2, h3[id]")].filter(
				(heading) => heading.getClientRects().length > 0,
			);
			setHeadings((old) =>
				old.length === found.length && old.every((node, at) => node === found[at])
					? old
					: found,
			);
		};
		read();
		// A page changes after its first show, such as when a tab opens.
		const observer = new MutationObserver(read);
		observer.observe(main.current!, { childList: true, subtree: true });
		observer.observe(document.documentElement, { attributeFilter: ["data-theme"] });
		return () => observer.disconnect();
	}, [main]);
	return headings;
}

/** The last heading above the top of the window. */
function useHere(headings: HTMLElement[]) {
	const [here, setHere] = useState(0);
	useEffect(() => {
		const mark = () =>
			setHere(
				Math.max(0, headings.filter((h) => h.getBoundingClientRect().top < 120).length - 1),
			);
		mark();
		addEventListener("scroll", mark, { passive: true });
		return () => removeEventListener("scroll", mark);
	}, [headings]);
	return here;
}

// The text of a heading without its count.
const title = (heading: HTMLElement) =>
	[...heading.childNodes]
		.filter((node) => !(node instanceof Element && node.matches(".count, .kind")))
		.map((node) => node.textContent)
		.join("");

function Line({ heading, here }: { heading: HTMLElement; here: boolean }) {
	const member = heading.tagName === "H3";
	return (
		<li>
			<button
				onClick={() => jump(heading, false)}
				aria-current={here || undefined}
				className={`toc-line ${member ? "pl-[2ch]" : "font-bold"}`}
			>
				{member && <KindIcon kind={heading.dataset.kind as Kind} />}
				<span className="truncate">{title(heading)}</span>
				{heading.dataset.count && <span className="ml-auto">{heading.dataset.count}</span>}
			</button>
		</li>
	);
}

export function Toc({ main }: { main: React.RefObject<HTMLElement | null> }) {
	const headings = useHeadings(main);
	const here = useHere(headings);
	// Keeps the marked name in view in a long list.
	const list = useRef<HTMLElement>(null);
	useEffect(() => {
		list.current?.querySelector("[aria-current]")?.scrollIntoView({ block: "nearest" });
	}, [here]);

	if (headings.length < 2) return null;
	return (
		<nav ref={list} className="toc hidden xl:block" aria-label="On this page">
			<div className="framed" box-="square">
				<h2 className="box-title">on this page</h2>
				<ul>
					{headings.map((heading, at) => (
						<Line key={at} heading={heading} here={at === here} />
					))}
				</ul>
				<button className="word mt-2" onClick={() => scrollTo({ top: 0 })}>
					top
				</button>
			</div>
		</nav>
	);
}
