import { useEffect, useRef, useState } from "react";
import { type Model, search } from "../lib/model";
import { KindIcon } from "../components/KindIcon";

type Props = { model: Model; initial: string; onClose: () => void };

export function Palette({ model, initial, onClose }: Props) {
	const [query, setQuery] = useState(initial);
	const [selected, setSelected] = useState(0);
	const dialog = useRef<HTMLDialogElement>(null);
	const list = useRef<HTMLUListElement>(null);
	const results = search(model, query);

	useEffect(() => dialog.current?.showModal(), []);
	useEffect(() => {
		list.current?.children[selected]?.scrollIntoView({ block: "nearest" });
	}, [selected]);

	const open = (path: string) => {
		location.hash = path;
		onClose();
	};
	const key = (event: React.KeyboardEvent) => {
		const step = { ArrowDown: 1, ArrowUp: -1 }[event.key];
		if (step && results.length) {
			event.preventDefault();
			setSelected((selected + step + results.length) % results.length);
		} else if (event.key === "Enter" && results[selected]) {
			open(results[selected].path);
		}
	};

	return (
		<dialog
			ref={dialog}
			onClose={onClose}
			onClick={(event) => event.target === dialog.current && onClose()}
			className="mx-auto mt-[12vh] w-[min(40rem,92vw)] overflow-hidden rounded-2xl border border-line bg-surface p-0 text-ink shadow-2xl backdrop:bg-black/50 backdrop:backdrop-blur-sm"
		>
			<input
				autoFocus
				value={query}
				onChange={(event) => {
					setQuery(event.target.value);
					setSelected(0);
				}}
				onKeyDown={key}
				placeholder="Find a declaration, or type #tag"
				aria-label="Search"
				className="w-full border-b border-line bg-transparent px-5 py-4 outline-none placeholder:text-muted"
			/>
			<ul ref={list} className="max-h-[55vh] overflow-y-auto p-2">
				{results.map((item, at) => (
					<li key={item.path}>
						<button
							onClick={() => open(item.path)}
							onMouseMove={() => setSelected(at)}
							className={`flex w-full items-center gap-3 rounded-lg px-3 py-2 text-left ${at === selected ? "bg-hover" : ""}`}
						>
							<KindIcon kind={item.kind} name={item.name} />
							<span className="font-mono text-[13px]">{item.path}</span>
							<span className="truncate text-sm text-muted">{item.summary}</span>
						</button>
					</li>
				))}
				{results.length === 0 && (
					<li className="px-3 py-6 text-center text-muted">Nothing matches.</li>
				)}
			</ul>
		</dialog>
	);
}
