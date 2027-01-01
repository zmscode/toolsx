// The docs reader, which `docs` opens in the window of the terminal. The page at
// the left is the `.md` file of one module, and it stays while the reader looks at
// names. The panel at the right has the files, or the name that the reader opened.

import { useScroll } from "motion/react";
import { type MouseEvent, memo, useEffect, useMemo, useRef, useState } from "react";
import { marks, toggleMark, visit } from "../lib/marks";
import type { Model } from "../lib/model";
import { Detail } from "./Detail";
import { Index, Module } from "./Document";
import { guide } from "./guide";
import { Meter } from "./Meter";
import { type Heading, Side, type Tab } from "./Side";

/** The module of the page, or "" for the list, and the names open in the panel. */
type Place = { page: string; names: string[] };

function placeOf(model: Model, path: string): Place {
	const project = model.entries[0].path;
	if (path === project) return { page: "", names: [] };
	const page = path.split(".").slice(0, 2).join(".");
	if (!path.startsWith(`${project}.`) || !model.byPath.has(page)) return { page: "", names: [path] };
	return { page, names: path === page ? [] : [path] };
}

// The `.md` files that arrived. A module without one has "".
const files = new Map<string, string>();

function useFile(model: Model, page: string) {
	const [, arrived] = useState(0);
	useEffect(() => {
		if (!page || files.has(page)) return;
		const name = model.byPath.get(page)!.name;
		void fetch(`/overview/${name}.md`).then(async (answer) => {
			files.set(page, answer.ok ? await answer.text() : "");
			arrived((count) => count + 1);
		});
	}, [model, page]);
	return files.get(page);
}

function useMarks() {
	const [saved, setSaved] = useState(marks);
	useEffect(() => {
		const change = () => setSaved(marks());
		addEventListener("markschange", change);
		return () => removeEventListener("markschange", change);
	}, []);
	return saved;
}

type Props = {
	model: Model;
	start: string;
	/** Tells the window which name the reader has, for its title. */
	onPath: (path: string) => void;
	onQuit: (page?: string) => void;
	/** False while the reader goes off the screen. */
	live: boolean;
};

// A drag of the window's edge draws the window again at each step, not the docs.
export const Reader = memo(Docs);

function Docs({ model, start, onPath, onQuit, live }: Props) {
	const [place, setPlace] = useState(() => placeOf(model, start));
	const past = useRef<Place[]>([]);
	const future = useRef<Place[]>([]);
	const [tab, setTab] = useState<Tab>("files");
	const [query, setQuery] = useState("");
	/** A narrow window shows the panel or the page, not the two. */
	const [beside, setBeside] = useState(() => placeOf(model, start).names.length > 0);
	const [here, setHere] = useState("");
	const box = useRef<HTMLDivElement>(null);
	const doc = useRef<HTMLDivElement>(null);
	const find = useRef<HTMLInputElement>(null);
	const saved = useMarks();
	const { scrollYProgress } = useScroll({ container: doc });

	const project = model.entries[0].path;
	const modules = model.children.get(project) ?? [];
	const name = place.names.at(-1);
	const current = name ?? (place.page || project);
	const text = useFile(model, place.page);
	const parsed = useMemo(() => (text === undefined ? undefined : guide(text)), [text]);
	const headings: Heading[] = (parsed?.sections ?? []).flatMap((section) => [
		{ id: section.id, title: section.title, sub: false },
		...section.groups.map((each) => ({
			id: `${section.id}-${each.id}`,
			title: each.title.replaceAll("`", ""),
			sub: true,
		})),
	]);

	useEffect(() => {
		onPath(current);
		if (current !== project) visit(current);
	}, [current, onPath, project]);
	useEffect(() => {
		doc.current!.scrollTop = 0;
		setHere("");
	}, [place.page]);
	// The page shows which of its names is open beside it.
	useEffect(() => {
		for (const link of doc.current!.querySelectorAll("a[href]"))
			link.toggleAttribute("data-open", link.getAttribute("href") === `#${name}`);
	}, [name, parsed]);
	// A control that went away leaves the keys with no place, so the page takes them.
	useEffect(() => {
		if (!box.current!.contains(document.activeElement)) doc.current!.focus({ preventScroll: true });
	}, [place, tab]);

	const go = (next: Place) => {
		past.current.push(place);
		future.current = [];
		setPlace(next);
	};
	/** A module opens in the page. Each other name opens beside it, and the page
	 * stays. A name from a list of the panel also brings its module. */
	const open = (path: string, listed: boolean) => {
		const next = placeOf(model, path);
		const aside = next.names.length > 0;
		go(aside && !listed ? { ...place, names: [...place.names, path] } : next);
		setBeside(aside);
		setQuery("");
	};
	const travel = (from: Place[], to: Place[]) => {
		const next = from.pop();
		if (!next) return;
		to.push(place);
		setPlace(next);
	};
	/** The next file or the last one, with no step in the history. The list of the
	 * modules is before the first file. */
	const browse = (step: number) => {
		const at = modules.findIndex((item) => item.path === place.page);
		const next = Math.max(-1, Math.min(modules.length - 1, at + step));
		setPlace({ page: modules[next]?.path ?? "", names: [] });
		setTab("files");
	};
	const search = () => {
		setPlace({ ...place, names: [] });
		setTab("files");
		setBeside(true);
		requestAnimationFrame(() => find.current?.focus());
	};
	const close = () => setPlace({ ...place, names: place.names.slice(0, -1) });
	const back = () => {
		if (place.names.length) close();
		else if (beside) setBeside(false);
		else if (place.page) go({ page: "", names: [] });
		else onQuit();
	};
	const save = () => void toggleMark(current);

	const key = (event: KeyboardEvent) => {
		const command = event.metaKey || event.ctrlKey;
		const typing = (event.target as HTMLElement).closest("input");
		// The backtick still closes the drop-down.
		if (event.altKey || event.key === "`" || (command && event.key !== "k")) return;
		// In the box for a name, each key is text, but two.
		if (typing && !command) {
			if (event.key === "Enter") box.current!.querySelector<HTMLElement>(".found")?.click();
			else if (event.key === "Escape") {
				setQuery("");
				doc.current!.focus();
			}
			return;
		}
		const actions: Record<string, () => void> = {
			j: () => browse(1),
			k: () => (command ? search() : browse(-1)),
			"/": search,
			s: search,
			Escape: back,
			Backspace: () => travel(past.current, future.current),
			"[": () => travel(past.current, future.current),
			"]": () => travel(future.current, past.current),
			m: save,
			q: () => onQuit(),
		};
		const act = actions[event.key];
		if (!act) return;
		// The page behind has keys of its own, which must not act now.
		event.stopPropagation();
		event.preventDefault();
		// `⌘K` is the search, not the `k` of the list of files.
		hit(command ? "/" : event.key);
		act();
	};
	/** The button of a key shows that the key was pressed. */
	const hit = (key: string) => {
		const button = box.current!.querySelector<HTMLElement>(`.reader-keys [data-keys~="${CSS.escape(key)}"]`);
		if (!button) return;
		button.classList.remove("hit");
		// A read of the width starts the animation again on a second press.
		void button.offsetWidth;
		button.classList.add("hit");
	};
	useEffect(() => {
		if (!live) return;
		addEventListener("keydown", key, true);
		return () => removeEventListener("keydown", key, true);
	});

	const click = (event: MouseEvent) => {
		const link = (event.target as HTMLElement).closest("a[href]");
		if (!link || event.metaKey || event.ctrlKey) return;
		const href = link.getAttribute("href")!;
		// An overview can link to another `.md` file.
		const file = /([\w-]+)\.md(#.*)?$/.exec(href)?.[1].toLowerCase();
		const path = href.startsWith("#")
			? decodeURIComponent(href.slice(1))
			: modules.find((item) => item.name.toLowerCase() === file)?.path;
		if (path) {
			event.preventDefault();
			open(path, link.matches(".side-body .found"));
		} else if (/^https?:/.test(href)) {
			link.setAttribute("target", "_blank");
			link.setAttribute("rel", "noreferrer");
		}
	};

	/** Marks the heading that the reader is at. */
	const scrolled = () => {
		const top = doc.current!.getBoundingClientRect().top + 120;
		const passed = [...doc.current!.querySelectorAll("[data-heading]")].filter(
			(each) => each.getBoundingClientRect().top < top,
		);
		setHere(passed.at(-1)?.id ?? "");
	};
	const jumpTo = (id: string) => {
		setBeside(false);
		requestAnimationFrame(() =>
			doc.current!.querySelector(`#${CSS.escape(id)}`)?.scrollIntoView({ behavior: "smooth" }),
		);
	};

	return (
		<div ref={box} className="reader" data-beside={beside || undefined} onClick={click}>
			<div ref={doc} className="reader-doc" tabIndex={-1} onScroll={scrolled}>
				<article className="reader-page">
					{!place.page ? (
						<Index model={model} />
					) : (
						parsed && <Module key={place.page} model={model} path={place.page} of={parsed} />
					)}
				</article>
			</div>
			<aside className="reader-side">
				{name ? (
					<Detail
						model={model}
						path={name}
						saved={saved.includes(name)}
						onBack={close}
						onSave={save}
						onPage={() => onQuit(name)}
					/>
				) : (
					<Side
						model={model}
						page={place.page}
						tab={tab === "saved" && !saved.length ? "files" : tab}
						onTab={setTab}
						headings={headings}
						here={here}
						onJump={jumpTo}
						saved={saved}
						query={query}
						onQuery={setQuery}
						find={find}
					/>
				)}
			</aside>
			<footer className="reader-keys mono">
				<button className="reader-extra" data-keys="j k" onClick={() => browse(1)}>
					<kbd>j k</kbd>next, last file
				</button>
				<button data-keys="/ s" onClick={search}>
					<kbd>/</kbd>find a name
				</button>
				<button data-keys="Escape" onClick={back}>
					<kbd>esc</kbd>back
				</button>
				<button className="reader-extra" data-keys="m" onClick={save}>
					<kbd>m</kbd>
					{saved.includes(current) ? "saved ★" : "save"}
				</button>
				<button className="reader-swap" onClick={() => setBeside(!beside)}>
					{beside ? "show page" : "show files"}
				</button>
				<Meter value={scrollYProgress} />
				<button className="reader-quit" data-keys="q" onClick={() => onQuit()}>
					<kbd>q</kbd>quit
				</button>
			</footer>
		</div>
	);
}
