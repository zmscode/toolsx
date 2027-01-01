// The window of the terminal. As a window it is the first page. As a drop-down it
// is over each other page. The docs reader makes it large.

import { AnimatePresence } from "motion/react";
import { useEffect, useRef, useState } from "react";
import { Boot, toBoot } from "../fx/Boot";
import { Decode } from "../fx/Decode";
import { ReaderScreen } from "../fx/ReaderScreen";
import type { Model } from "../lib/model";
import { quit } from "../lib/quit";
import { zoomKeys } from "../lib/zoom";
import { type State, closeDocs, closeSide, mount, openSide, read } from "../term/session";
import { Editor } from "./Editor";
import { Hover } from "./Hover";
import { Resize, type Size } from "./Resize";

type Props = { model: Model; onExit: () => void; drop?: boolean };

export function Terminal({ model, onExit, drop }: Props) {
	const box = useRef<HTMLDivElement>(null);
	// The drop-down leaves the browser's zoom to the page under it.
	useEffect(() => (drop ? undefined : zoomKeys()), [drop]);
	// The window powers on with the boot log, once in each tab.
	const [power] = useState(() => !drop && toBoot());
	const [{ title, big, reading, side, peek }, setState] = useState<State>({
		title: "",
		big: false,
		reading: null,
		side: null,
		peek: null,
	});
	const docked = !drop && side !== null;
	// The size that the reader gave the window, for the shell and for the docs.
	const [sizes, setSizes] = useState<{ shell?: Size; docs?: Size }>({});
	const mode = big ? "docs" : "shell";
	const size = sizes[mode];
	// The window moves to its new size when the mode changes, and only then.
	const [morph, setMorph] = useState({ big, docked, on: false });
	if (morph.big !== big || morph.docked !== docked) setMorph({ big, docked, on: true });
	useEffect(() => {
		if (!morph.on) return;
		const done = setTimeout(() => setMorph((old) => ({ ...old, on: false })), 320);
		return () => clearTimeout(done);
	}, [morph]);
	useEffect(() => {
		// The editor needs a window that is wide enough for the two.
		const dock = () => !drop && innerWidth >= 760;
		void mount(box.current!, { model, onExit, onState: setState, dock });
	}, [model, onExit, drop]);
	return (
		<>
		<section
			className={`ghostty ${drop ? "ghostty-drop" : ""} ${big ? "ghostty-big ghostty-reading" : ""} ${morph.on ? "ghostty-morph" : ""} ${power ? "ghostty-power" : ""} ${docked ? "ghostty-dock" : ""}`}
			aria-label="Terminal"
			style={size && !docked ? (drop ? { height: size.height } : size) : undefined}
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
					<span className="truncate">{reading === null ? title : <Decode text={title} />}</span>
				</header>
			)}
			<div className="ghostty-screen">
				<div ref={box} className="contents" />
				{!drop && <Boot model={model} />}
				<AnimatePresence>
					{reading !== null && (
						<ReaderScreen key="reader" model={model} start={reading} onPath={read} onQuit={closeDocs} />
					)}
				</AnimatePresence>
			</div>
		</section>
			{docked && <Editor model={model} path={side} onOpen={openSide} onClose={closeSide} />}
			{peek && <Hover model={model} at={peek} />}
		</>
	);
}
