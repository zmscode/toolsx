// The window beside the terminal: a small editor that only reads, with the tree
// of the project at its left.

import { type KeyboardEvent, type RefObject, memo, useEffect, useMemo, useRef, useState } from "react";
import { Source } from "../components/Source";
import { FOLDER, home, isDirectory, look, members } from "../lib/kinds";
import { type Entry, type Model, search } from "../lib/model";
import * as zig from "../lib/zig";

type Props = { model: Model; path: string; onOpen: (path: string) => void; onClose: () => void };

/** `stdx.fmt.parseBool` gives `stdx` and `stdx.fmt`. */
const above = (path: string) =>
	path
		.split(".")
		.slice(0, -1)
		.map((_, at, all) => all.slice(0, at + 1).join("."));

/** The keys, as `?` shows them. */
const KEYS = [
	["j k", "move in the file or the tree"],
	["d u", "half a screen down and up"],
	["g G", "the top or the end"],
	["← →", "close or open a folder of the tree"],
	["enter", "open the name"],
	["tab", "go to the next part"],
	["/", "filter the names"],
	["?", "show or hide these keys"],
	["esc", "back one step"],
	["q", "close the editor"],
];

type TreeProps = Omit<Props, "onClose"> & { find: RefObject<HTMLInputElement | null> };

function Tree({ model, path, onOpen, find }: TreeProps) {
	const [query, setQuery] = useState("");
	const found = query ? search(model, query) : [];
	const [open, setOpen] = useState(() => new Set<string>());
	const box = useRef<HTMLElement>(null);
	// The tree opens down to the name that the editor shows.
	useEffect(() => {
		setOpen((old) => new Set([...old, ...above(path), path]));
		requestAnimationFrame(() =>
			box.current?.querySelector("[aria-current]")?.scrollIntoView({ block: "nearest" }),
		);
	}, [path]);

	const pick = (item: Entry) => {
		// A second click on the open directory closes it.
		if (item.path === path)
			setOpen((old) => {
				const next = new Set(old);
				if (!next.delete(item.path)) next.add(item.path);
				return next;
			});
		else onOpen(item.path);
	};
	const toggle = (item: Entry, wanted: boolean) =>
		setOpen((old) => {
			const next = new Set(old);
			if (wanted) next.add(item.path);
			else next.delete(item.path);
			return next;
		});
	const branch = (item: Entry, depth: number) => {
		const inside = isDirectory(model, item);
		return (
			<li key={item.path}>
				<button
					style={{ paddingLeft: 8 + depth * 14 }}
					aria-current={item.path === path ? "true" : undefined}
					aria-expanded={inside ? open.has(item.path) : undefined}
					onClick={() => pick(item)}
					onKeyDown={(event) => {
						if (!inside || (event.key !== "ArrowLeft" && event.key !== "ArrowRight")) return;
						event.preventDefault();
						toggle(item, event.key === "ArrowRight");
					}}
				>
					<i>{inside ? (open.has(item.path) ? "▾" : "▸") : ""}</i>
					<span style={{ color: look(item).css }}>{look(item).icon}</span>
					{item.name}
				</button>
				{inside && open.has(item.path) && (
					<ul>{members(model, item).map((each) => branch(each, depth + 1))}</ul>
				)}
			</li>
		);
	};
	return (
		<nav ref={box} className="editor-tree" aria-label="Files">
			<input
				ref={find}
				value={query}
				placeholder="/ filter"
				aria-label="Filter the names"
				onChange={(event) => setQuery(event.target.value)}
				onKeyDown={(event) => {
					if (event.key === "Enter" && found[0]) onOpen(found[0].path);
					if (event.key === "Enter" || event.key === "Escape") setQuery("");
				}}
			/>
			{query ? (
				<ul>
					{found.map((item) => (
						<li key={item.path}>
							<button
								style={{ paddingLeft: 8 }}
								onClick={() => {
									setQuery("");
									onOpen(item.path);
								}}
							>
								<span style={{ color: look(item).css }}>{look(item).icon}</span>
								{item.path}
							</button>
						</li>
					))}
					{!found.length && <li className="editor-none">No name matches "{query}". Press Esc.</li>}
				</ul>
			) : (
				<ul>{branch(model.entries[0], 0)}</ul>
			)}
		</nav>
	);
}

/** An overview file, with the colours that an editor gives to Markdown. */
function Markdown({ text }: { text: string }) {
	let fence = false;
	return (
		<div className="editor-text">
			{text.split("\n").map((line, at) => {
				const edge = line.startsWith("```");
				const kind = edge || fence ? "code" : line.startsWith("#") ? "head" : /^\s*[-*] /.test(line) ? "item" : "";
				if (edge) fence = !fence;
				return (
					<div key={at} className={kind}>
						<b>{at + 1}</b>
						<span>{line}</span>
					</div>
				);
			})}
		</div>
	);
}

/** The `.md` file of a module, or "" when it has none. */
function useOverview(model: Model, item: Entry | undefined) {
	const module = item && above(item.path).length === 1 ? item.name : "";
	const [found, setFound] = useState({ module: "", text: "" });
	useEffect(() => {
		if (!module) return;
		void fetch(`/overview/${module}.md`).then(async (answer) =>
			setFound({ module, text: answer.ok ? await answer.text() : "" }),
		);
	}, [module]);
	return found.module === module ? found.text : "";
}

export const Editor = memo(function Editor({ model, path, onOpen, onClose }: Props) {
	const item = model.byPath.get(path);
	const file = useMemo(() => {
		if (!item) return null;
		const { index } = zig.resolve(item.index);
		return { name: zig.file(index), html: zig.source(index), lines: zig.lineNumbers(index) };
	}, [item]);
	const overview = useOverview(model, item);
	const [tab, setTab] = useState<"zig" | "md">("zig");
	const text = useRef<HTMLDivElement>(null);
	const shown = tab === "md" && overview ? "md" : "zig";
	const [help, setHelp] = useState(false);
	const find = useRef<HTMLInputElement>(null);
	useEffect(() => {
		setTab("zig");
		text.current!.scrollTop = 0;
	}, [path]);

	const key = (event: KeyboardEvent) => {
		if (event.metaKey || event.ctrlKey || event.altKey) return;
		const target = event.target as HTMLElement;
		// In the filter, each key is text. `Esc` leaves it.
		if (target.tagName === "INPUT") {
			if (event.key === "Escape") event.currentTarget.querySelector<HTMLElement>(".editor-buffer")!.focus();
			return;
		}
		const by = (y: number) => text.current!.scrollBy({ top: y });
		/** In the tree, up and down go to the next name. Elsewhere they scroll. */
		const move = (step: number) => {
			const tree = target.closest(".editor-tree");
			if (!tree) return by(step * 40);
			const rows = [...tree.querySelectorAll("button")];
			rows[rows.indexOf(target as HTMLButtonElement) + step]?.focus();
		};
		const act = {
			q: onClose,
			Escape: () => (help ? setHelp(false) : onClose()),
			"?": () => setHelp(!help),
			"/": () => find.current!.focus(),
			j: () => move(1),
			k: () => move(-1),
			ArrowDown: () => move(1),
			ArrowUp: () => move(-1),
			d: () => by(text.current!.clientHeight / 2),
			u: () => by(-text.current!.clientHeight / 2),
			g: () => by(-text.current!.scrollHeight),
			G: () => by(text.current!.scrollHeight),
		}[event.key];
		if (!act) return;
		event.preventDefault();
		event.stopPropagation();
		act();
	};
	const base = file?.name.split("/").pop() ?? "";

	return (
		<section className="ghostty editor" aria-label="Editor" tabIndex={-1} onKeyDown={key}>
			<header className="ghostty-title">
				<span className="lights">
					<button onClick={onClose} aria-label="Close the editor" title="Close">
						<svg viewBox="0 0 14 14" aria-hidden>
							<path d="M4.5 4.5l5 5m0-5l-5 5" />
						</svg>
					</button>
					<span aria-hidden />
					<span aria-hidden />
				</span>
				<span aria-hidden>{FOLDER}</span>
				<span className="truncate">edit {home(path)}</span>
			</header>
			<div className="editor-body">
				<Tree model={model} path={path} onOpen={onOpen} find={find} />
				<div className="editor-main">
					<div className="editor-tabs" role="tablist">
						<button role="tab" aria-selected={shown === "zig"} onClick={() => setTab("zig")}>
							{base}
						</button>
						{overview && (
							<button role="tab" aria-selected={shown === "md"} onClick={() => setTab("md")}>
								{item!.name}.md
							</button>
						)}
					</div>
					<div ref={text} className="editor-buffer" tabIndex={0}>
						{shown === "md" ? (
							<Markdown text={overview} />
						) : (
							file && <Source html={file.html} lines={file.lines} />
						)}
					</div>
					<footer className="editor-status">
						<b>NORMAL</b>
						<span className="truncate">{shown === "md" ? `${item!.name}.md` : file?.name}</span>
						<span className="editor-keys">read only · / filter · ? keys · q close</span>
						<span>{shown}</span>
					</footer>
				</div>
				{help && (
					<dl className="editor-help">
						{KEYS.map(([key, does]) => (
							<div key={key}>
								<dt>{key}</dt>
								<dd>{does}</dd>
							</div>
						))}
					</dl>
				)}
			</div>
		</section>
	);
});
