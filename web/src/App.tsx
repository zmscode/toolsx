import { AnimatePresence, LazyMotion, MotionConfig, domMax } from "motion/react";
import * as m from "motion/react-m";
import { useCallback, useEffect, useRef, useState } from "react";
import { ManRule, SeeAlso } from "./shell/Man";
import { Pager } from "./shell/Pager";
import { run } from "./lib/commands";
import { isInline } from "./lib/groups";
import { visit } from "./lib/marks";
import { Header } from "./shell/Header";
import { type Model, buildModel } from "./lib/model";
import { Page } from "./pages/Page";
import { place } from "./lib/place";
import { Palette } from "./shell/Palette";
import { Peek } from "./shell/Peek";
import { Preview } from "./shell/Preview";
import { usePeek } from "./lib/usePeek";
import { Sidebar } from "./shell/Sidebar";
import { Terminal } from "./shell/Terminal";
import { Home } from "./pages/Home";
import { moveTo } from "./term/session";
import { Toc } from "./shell/Toc";
import { QUICK } from "./lib/motion";
import * as zig from "./lib/zig";

const hashPath = () => decodeURIComponent(location.hash.slice(1).split("?")[0]);

function usePath() {
	const [path, setPath] = useState(hashPath);
	useEffect(() => {
		const change = () => setPath(hashPath());
		addEventListener("hashchange", change);
		return () => removeEventListener("hashchange", change);
	}, []);
	return path;
}

// `⌘K` and `s` open the search. The pager has the other keys.
function useKeys(search: () => void) {
	useEffect(() => {
		const key = (event: KeyboardEvent) => {
			const command = event.metaKey || event.ctrlKey;
			const typing = (event.target as HTMLElement).closest("input, select, textarea");
			if (
				(command && event.key.toLowerCase() === "k") ||
				(!command && !typing && event.key === "s")
			) {
				event.preventDefault();
				search();
			}
		};
		addEventListener("keydown", key);
		return () => removeEventListener("keydown", key);
	}, [search]);
}

// The key under `Escape` opens the terminal, as in some games.
function useBacktick(toggle: () => void) {
	useEffect(() => {
		const key = (event: KeyboardEvent) => {
			const typing = (event.target as HTMLElement).closest("input, select, textarea");
			if (event.key !== "`" || typing || event.metaKey || event.ctrlKey) return;
			event.preventDefault();
			toggle();
		};
		addEventListener("keydown", key);
		return () => removeEventListener("keydown", key);
	}, [toggle]);
}

const nothing = () => {};
const openSearch = { run: (_: string) => {} };
const search = () => openSearch.run("");

function Shell({ model }: { model: Model }) {
	const path = usePath();
	const main = useRef<HTMLElement>(null);
	const [query, setQuery] = useState<string | null>(null);
	const [menu, setMenu] = useState(false);
	const name = model.entries.find((item) => !item.path.includes("."))?.name ?? "api";
	openSearch.run = setQuery;
	const page = path.startsWith("src/") ? "" : place(model, path).page;
	const peek = usePeek(model, page);
	const beside = peek.stack.length > 0;
	useKeys(search);
	const [terminal, setTerminal] = useState(false);
	const toggle = () => {
		const item = model.byPath.get(page);
		// The terminal starts where the reader is.
		if (!terminal && item) moveTo(isInline(item) ? page.slice(0, page.lastIndexOf(".")) : page);
		setTerminal(!terminal);
	};
	// The first page has its own terminal.
	useBacktick(path ? toggle : nothing);
	const close = useCallback(() => setTerminal(false), []);
	useEffect(() => setTerminal(false), [path]);
	const source = () => {
		const item = model.byPath.get(page);
		if (item) location.hash = `src/${zig.file(item.index)}`;
	};
	const context = { model, path: page, search: setQuery, source, terminal: path ? toggle : nothing };
	useEffect(() => {
		if (model.byPath.has(page)) visit(page);
	}, [model, page]);
	useEffect(() => {
		setMenu(false);
		document.title = path ? `${path} · ${name} docs` : `${name} docs`;
	}, [path, name]);

	const palette = query !== null && (
		<Palette model={model} initial={query} onClose={() => setQuery(null)} />
	);
	// The first page is the desktop, and it has no part of the manual around it.
	if (!path)
		return (
			<>
				<Home model={model} />
				{palette}
			</>
		);

	return (
		<>
			<Preview model={model} />
			<Header
				name={name}
				onMenu={() => setMenu(!menu)}
				onSearch={search}
				onTerminal={toggle}
				onRandom={() => run({ ...context, help: () => {} }, "random")}
			/>
			<Sidebar model={model} path={page} open={menu} />
			<main
				ref={main}
				onClick={peek.click}
				className={`min-w-0 px-4 pb-16 pt-14 sm:px-6 lg:pl-[calc(var(--side)+1.5rem)] ${beside ? "xl:pr-[calc(var(--sheet)+1.5rem)]" : "xl:pr-64"}`}
			>
				{/* The key makes each new page come in. */}
				<div key={page || path} className="page mx-auto">
					<ManRule path={page || path} name={name} />
					<Page model={model} path={path} onTag={setQuery} />
					<SeeAlso model={model} path={page} />
					<ManRule path={page || path} name={name} foot />
				</div>
			</main>
			{!beside && <Toc main={main} />}
			{terminal && path && <Terminal model={model} onExit={close} drop />}
			<Pager {...context} title={`${(page || path || name).split(".").pop()!.replace("~", "")}(3)`} />
			<AnimatePresence>
				{beside && (
					<m.div
						// Above the page, so the panel is in front of it while it leaves.
						className="relative z-20"
						onClick={peek.click}
						initial={{ opacity: 0, x: 48 }}
						animate={{ opacity: 1, x: 0 }}
						exit={{ opacity: 0, x: 48 }}
						transition={QUICK}
					>
						<Peek
							model={model}
							stack={peek.stack}
							onBack={peek.back}
							onClose={peek.close}
						/>
					</m.div>
				)}
			</AnimatePresence>
			{palette}
		</>
	);
}

export function App() {
	const [model, setModel] = useState<Model | null>(null);
	const [failure, setFailure] = useState("");
	useEffect(() => {
		loading.then(setModel, (error) => setFailure(String(error.message ?? error)));
	}, []);
	if (model)
		return (
			<LazyMotion features={domMax} strict>
				<MotionConfig reducedMotion="user">
					<Shell model={model} />
				</MotionConfig>
			</LazyMotion>
		);
	return (
		<p className="grid h-screen place-items-center px-6 text-center text-muted">
			{failure || "Reading the sources…"}
		</p>
	);
}

// The sources load one time, also when React runs an effect two times.
const loading = zig.load().then(buildModel);
