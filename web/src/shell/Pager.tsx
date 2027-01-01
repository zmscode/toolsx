// The status line at the bottom, with the keys of `less` and a `:` line.

import { useEffect, useRef, useState } from "react";
import { COMMANDS, type Context, complete, run } from "../lib/commands";
import * as finder from "../lib/find";
import { hints } from "../lib/hints";

const KEYS = [
	["j k", "Down or up one line."],
	["d u", "Down or up half a screen."],
	["f b Space", "Down or up one screen."],
	["g G", "To the top or the end."],
	["/", "Find in this page."],
	["n N", "Next or previous match, or section."],
	[":", "Command line. Tab completes."],
	["s  ⌘K", "Search all names."],
	["o", "Label each link, then type one."],
	["m", "Mark this page."],
	["v", "Show the source file."],
	["`", "Open or close the terminal."],
	["q", "Go back."],
	["h ?", "Show or hide this help."],
];
const LINE = 24;

function section(step: 1 | -1) {
	const tops = [...document.querySelectorAll("main h2.heading, main h3[id]")]
		.map((node) => node.getBoundingClientRect().top - 72)
		.filter((top) => top * step > 2);
	const next = step === 1 ? tops[0] : tops[tops.length - 1];
	if (next !== undefined) scrollBy({ top: next });
}

const moves: Record<string, () => void> = {
	j: () => scrollBy({ top: LINE }),
	k: () => scrollBy({ top: -LINE }),
	d: () => scrollBy({ top: innerHeight / 2 }),
	u: () => scrollBy({ top: -innerHeight / 2 }),
	f: () => scrollBy({ top: innerHeight - 96 }),
	b: () => scrollBy({ top: 96 - innerHeight }),
	" ": () => scrollBy({ top: innerHeight - 96 }),
	g: () => scrollTo({ top: 0 }),
	G: () => scrollTo({ top: document.body.scrollHeight }),
	q: () => history.back(),
	o: hints,
};

function usePosition(path: string) {
	const [at, setAt] = useState({ line: 1, percent: 0 });
	useEffect(() => {
		const read = () => {
			const rest = document.documentElement.scrollHeight - innerHeight;
			setAt({
				line: Math.round(scrollY / LINE) + 1,
				percent: rest > 0 ? Math.round((scrollY / rest) * 100) : 100,
			});
		};
		read();
		addEventListener("scroll", read, { passive: true });
		const resized = new ResizeObserver(read);
		resized.observe(document.body);
		return () => {
			removeEventListener("scroll", read);
			resized.disconnect();
		};
	}, [path]);
	return at;
}

type Mode = ":" | "/";
type PromptProps = { mode: Mode; context: Context; done: (line: string | null) => void };

// The lines of the `:` line from before, the last one first.
const past: string[] = [];

function Prompt({ mode, context, done }: PromptProps) {
	const [line, setLine] = useState("");
	const [choices, setChoices] = useState<string[]>([]);
	const at = useRef(-1);
	const key = (event: React.KeyboardEvent) => {
		event.stopPropagation();
		if (event.key === "Enter") return done(line);
		if (event.key === "Escape" || (event.key === "Backspace" && !line)) return done(null);
		if (event.key === "Tab" && mode === ":") {
			event.preventDefault();
			const next = complete(context, line);
			setLine(next.line);
			setChoices(next.choices);
		}
		const step = { ArrowUp: 1, ArrowDown: -1 }[event.key];
		if (step && mode === ":") {
			event.preventDefault();
			at.current = Math.max(-1, Math.min(past.length - 1, at.current + step));
			setLine(past[at.current] ?? "");
		}
	};
	return (
		<>
			{choices.length > 0 && <div className="choices">{choices.join("   ")}</div>}
			<label className="prompt">
				{mode}
				<input
					autoFocus
					value={line}
					onChange={(event) => {
						setLine(event.target.value);
						setChoices([]);
					}}
					onKeyDown={key}
					onBlur={() => done(null)}
					aria-label={mode === ":" ? "Command" : "Find in this page"}
					className="filter"
					spellCheck={false}
					autoCapitalize="off"
				/>
			</label>
		</>
	);
}

function Help({ close }: { close: () => void }) {
	return (
		<div className="help" box-="double" role="dialog" aria-label="Help">
			<button className="box-title" onClick={close}>
				help [x]
			</button>
			<dl>
				{KEYS.map(([keys, does]) => (
					<div key={keys} className="contents">
						<dt>{keys}</dt>
						<dd>{does}</dd>
					</div>
				))}
				{Object.entries(COMMANDS).map(([name, { about }]) => (
					<div key={name} className="contents">
						<dt>:{name}</dt>
						<dd>{about}</dd>
					</div>
				))}
			</dl>
		</div>
	);
}

type Props = Omit<Context, "help"> & { title: string };

export function Pager(props: Props) {
	const { path, title } = props;
	const { line, percent } = usePosition(path);
	const [help, setHelp] = useState(false);
	const [mode, setMode] = useState<Mode | null>(null);
	const [message, setMessage] = useState("");
	const matches = useRef<{ list: Range[]; at: number }>({ list: [], at: 0 });
	const context: Context = { ...props, help: () => setHelp(true) };
	const latest = useRef(context);
	latest.current = context;

	const forget = () => {
		matches.current = { list: [], at: 0 };
		finder.clear();
		setMessage("");
	};
	// A new page closes the help and ends the find.
	useEffect(() => {
		setHelp(false);
		forget();
	}, [path]);

	const step = (by: 1 | -1) => {
		const { list, at } = matches.current;
		if (!list.length) return section(by);
		const next = (at + by + list.length) % list.length;
		matches.current.at = next;
		finder.show(list[next]);
		setMessage(`match ${next + 1} of ${list.length}`);
	};

	const done = (text: string | null) => {
		const was = mode;
		setMode(null);
		if (text === null) return;
		if (was === ":") {
			past.unshift(text);
			setMessage(run(latest.current, text) || "");
			return;
		}
		const list = finder.find(text);
		matches.current = { list, at: -1 };
		if (list.length) step(1);
		else setMessage("Pattern not found");
	};

	useEffect(() => {
		const key = (event: KeyboardEvent) => {
			const target = event.target as HTMLElement;
			if (event.metaKey || event.ctrlKey || event.altKey) return;
			if (target.closest("input, select, textarea, dialog")) return;
			// A space on a button or a link belongs to it.
			if (event.key === " " && target.closest("button, a")) return;
			const { key: name } = event;
			if (name === "h" || name === "?") setHelp((old) => !old);
			else if (name === "Escape") {
				setHelp(false);
				forget();
			} else if (name === ":" || name === "/") setMode(name);
			else if (name === "n") step(1);
			else if (name === "N") step(-1);
			else if (name === "m") setMessage(run(latest.current, "mark") || "");
			else if (name === "v") latest.current.source();
			else if (moves[name]) moves[name]();
			else return;
			event.preventDefault();
		};
		addEventListener("keydown", key);
		return () => removeEventListener("keydown", key);
	}, []);

	return (
		<>
			{help && <Help close={() => setHelp(false)} />}
			<div className="status">
				{mode ? (
					<Prompt mode={mode} context={context} done={done} />
				) : (
					<>
						<button onClick={() => setMode(":")} className="truncate">
							{message || `Manual page ${title} line ${line} (press h for help or : for a command)`}
							<span className="cursor" aria-hidden />
						</button>
						<span>{percent >= 100 ? "(END)" : `${percent}%`}</span>
					</>
				)}
			</div>
		</>
	);
}
