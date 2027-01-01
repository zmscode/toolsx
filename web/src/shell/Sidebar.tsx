// Each module in one list, as `ls` shows them. Below them, the types
// of the current module. A filter finds any declaration.

import { useEffect, useRef, useState } from "react";
import { KindIcon } from "../components/KindIcon";
import { isInline } from "../lib/groups";
import { type Entry, type Model, search } from "../lib/model";

const within = (path: string, parent: string) => path === parent || path.startsWith(`${parent}.`);

/** The modules and types directly in `path`. */
const parts = (model: Model, path: string) =>
	(model.children.get(path) ?? []).filter((child) => !isInline(child));

function Tile({ model, item, path }: { model: Model; item: Entry; path: string }) {
	const total = (model.children.get(item.path) ?? []).length;
	return (
		<li>
			<a
				href={`#${item.path}`}
				title={`${item.summary} (${total} public names)`}
				aria-current={within(path, item.path) ? "page" : undefined}
				className="tile"
				translate="no"
			>
				{item.name}
				<span className="text-muted">{item.kind === "module" ? "/" : ""}</span>
			</a>
		</li>
	);
}

// The types of the module, and of each type on the way to the current page.
function Inside({ model, item, path }: { model: Model; item: Entry; path: string }) {
	const found = parts(model, item.path);
	if (!found.length) return null;
	return (
		<ul className="inside">
			{found.map((child) => (
				<li key={child.path}>
					<a
						href={`#${child.path}`}
						title={child.summary}
						aria-current={child.path === path ? "page" : undefined}
						className="side-row"
						translate="no"
					>
						<KindIcon kind={child.kind} name={child.name} />
						<span className="truncate">{child.name}</span>
					</a>
					{within(path, child.path) && <Inside model={model} item={child} path={path} />}
				</li>
			))}
		</ul>
	);
}

function Results({ model, query }: { model: Model; query: string }) {
	const found = search(model, query);
	if (!found.length) return <p className="px-2 text-muted">No declaration matches.</p>;
	return (
		<ul>
			{found.map((item) => (
				<li key={item.path}>
					<a href={`#${item.path}`} title={item.summary} className="side-row" translate="no">
						<KindIcon kind={item.kind} name={item.name} />
						<span className="truncate">{item.name}</span>
						<span className="ml-auto max-w-1/2 truncate text-[11px] text-muted">
							{item.path.slice(0, -item.name.length - 1)}
						</span>
					</a>
				</li>
			))}
		</ul>
	);
}

function Modules({ model, path }: { model: Model; path: string }) {
	const packages = model.entries.filter((item) => !item.path.includes("."));
	const current = packages.find((item) => within(path, item.path)) ?? packages[0];
	const tiles = parts(model, current.path);
	const open = tiles.find((item) => within(path, item.path));
	const below = useRef<HTMLElement>(null);
	useEffect(() => {
		below.current?.querySelector("[aria-current]")?.scrollIntoView({ block: "nearest" });
	}, [path]);
	return (
		<>
			{packages.length > 1 && (
				<ul className="mb-3 flex flex-wrap gap-1">
					{packages.map((pack) => (
						<li key={pack.path}>
							<a
								href={`#${pack.path}`}
								aria-current={pack === current ? "true" : undefined}
								className="chip block aria-[current]:bg-accent aria-[current]:text-canvas"
							>
								{pack.name}
							</a>
						</li>
					))}
				</ul>
			)}
			<div className="framed" box-="square">
			<h2 className="box-title">modules</h2>
			<ul className="grid grid-cols-[repeat(auto-fill,minmax(5rem,1fr))] gap-x-2">
				{tiles.map((item) => (
					<Tile key={item.path} model={model} item={item} path={path} />
				))}
			</ul>
			</div>
			<section ref={below}>
				{open && parts(model, open.path).length > 0 && (
					<>
						<div className="framed mt-3" box-="square">
						<h2 className="box-title">in {open.name}</h2>
						<Inside model={model} item={open} path={path} />
					</div>
					</>
				)}
			</section>
		</>
	);
}

/** Drags the edge of the sidebar. */
function resize(down: React.PointerEvent<HTMLDivElement>) {
	down.preventDefault();
	const grip = down.currentTarget;
	grip.setPointerCapture(down.pointerId);
	const move = (event: PointerEvent) => {
		const width = Math.min(480, Math.max(200, event.clientX));
		document.documentElement.style.setProperty("--side", `${width}px`);
	};
	grip.addEventListener("pointermove", move);
	grip.addEventListener("pointerup", () => grip.removeEventListener("pointermove", move), {
		once: true,
	});
}

export function Sidebar({ model, path, open }: { model: Model; path: string; open: boolean }) {
	const [query, setQuery] = useState("");
	// A new page ends the search.
	useEffect(() => setQuery(""), [path]);
	return (
		<>
			<nav
				aria-label="Modules"
				className={`fixed bottom-0 left-0 top-10 z-10 flex w-(--side) flex-col border-r border-line bg-canvas font-mono text-[13px] lg:flex ${open ? "" : "hidden"}`}
			>
				<label className="filter-box">
					filter:
					<input
						type="search"
						value={query}
						onChange={(event) => setQuery(event.target.value)}
						onKeyDown={(event) => {
							if (event.key === "Escape") setQuery("");
							const first = search(model, query)[0];
							if (event.key === "Enter" && query && first) location.hash = first.path;
						}}
						placeholder="type a name"
						aria-label="Filter declarations"
						className="filter min-w-0 flex-1 bg-transparent placeholder:text-muted"
					/>
				</label>
				<div className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-3 pb-3">
					{query.trim() ? (
						<Results model={model} query={query} />
					) : (
						<Modules model={model} path={path} />
					)}
				</div>
			</nav>
			<div
				onPointerDown={resize}
				className="fixed bottom-0 left-[calc(var(--side)-3px)] top-10 z-20 hidden w-1.5 cursor-col-resize hover:bg-accent/60 lg:block"
			/>
		</>
	);
}
