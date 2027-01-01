// The window of the terminal. As a window it is the first page. As a drop-down it
// is over each other page. The docs reader makes it large.

import { useEffect, useRef, useState } from "react";
import type { Model } from "../lib/model";
import { quit } from "../lib/quit";
import { Reader } from "../reader/Reader";
import { type State, closeDocs, mount, read } from "../term/session";
import { Resize, type Size } from "./Resize";

type Props = { model: Model; onExit: () => void; drop?: boolean };

export function Terminal({ model, onExit, drop }: Props) {
	const box = useRef<HTMLDivElement>(null);
	const [{ title, big, reading }, setState] = useState<State>({
		title: "",
		big: false,
		reading: null,
	});
	// The size that the reader gave the window, for the shell and for the docs.
	const [sizes, setSizes] = useState<{ shell?: Size; docs?: Size }>({});
	const mode = big ? "docs" : "shell";
	const size = sizes[mode];
	useEffect(() => void mount(box.current!, { model, onExit, onState: setState }), [model, onExit]);
	return (
		<section
			className={`ghostty ${drop ? "ghostty-drop" : ""} ${big ? "ghostty-big ghostty-reading" : ""}`}
			aria-label="Terminal"
			style={size && (drop ? { height: size.height } : size)}
		>
			<Resize drop={drop} onSize={(next) => setSizes((old) => ({ ...old, [mode]: next }))} />
			{!drop && (
				<header className="ghostty-title">
					<span className="lights">
						<button onClick={() => void quit()} aria-label="Close: stop the docs server" title="Quit">
							<svg viewBox="0 0 14 14" aria-hidden>
								<path d="M4.5 4.500l5 5m0-5l-5 5" />
							</svg>
						</button>
						{/* The other two are for show. */}
						<span aria-hidden>
							<svg viewBox="0 0 14 14">
								<path d="M3.500 7h7" />
							</svg>
						</span>
						<span aria-hidden>
							<svg viewBox="0 0 14 14">
								<path d="M7 3.500v7M3.500 7h7" />
							</svg>
						</span>
					</span>
					<svg viewBox="0 0 16 14" aria-hidden className="size-[15px]">
						<path d="M0 1h6l2 2h8v10H0z" fill="currentColor" />
					</svg>
					<span className="truncate">{title}</span>
				</header>
			)}
			<div className="ghostty-screen">
				<div ref={box} className="contents" />
				{reading !== null && (
					<Reader model={model} start={reading} onPath={read} onQuit={closeDocs} />
				)}
			</div>
		</section>
	);
}
