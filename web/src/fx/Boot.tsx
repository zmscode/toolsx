// A short log while the window powers on, once in each tab, as a machine that
// starts. Its numbers are real: the times and sizes of the two files that the
// page loaded, and the counts of the names. A key or a click ends it.

import { AnimatePresence } from "motion/react";
import * as m from "motion/react-m";
import { useEffect, useState } from "react";
import { type Env, useEnv } from "../lib/env";
import type { Model } from "../lib/model";
import { reduced } from "../lib/motion";

/** The seconds from one line to the next. */
const STEP = 0.09;

/** The log has not run in this tab, and the person accepts motion. */
export const toBoot = () => !reduced() && !sessionStorage.getItem("booted");

const size = (bytes: number) =>
	bytes < 1e6 ? `${Math.round(bytes / 1e3)} kB` : `${(bytes / 1e6).toFixed(1)} MB`;

/** Each line, with the milliseconds from the start of the page. */
function log(model: Model, env: Env, now: number): [number, string][] {
	const loaded = performance.getEntriesByType("resource") as PerformanceResourceTiming[];
	const files = ["main.wasm", "sources.tar"].flatMap((name): [number, string][] => {
		const file = loaded.find((each) => each.name.endsWith(`/${name}`));
		return file ? [[file.responseEnd, `${name.padEnd(13)}${size(file.decodedBodySize)}`]] : [];
	});
	const modules = model.children.get(model.entries[0].path)?.length ?? 0;
	return [
		...files,
		[now, `${modules} modules, ${model.entries.length - 1} public names`],
		...(env.zig ? [[now, `zig ${env.zig}, on ${env.branch}`] as [number, string]] : []),
		[now, "ready"],
	];
}

export function Boot({ model }: { model: Model }) {
	const env = useEnv();
	const [on, setOn] = useState(toBoot);
	const [now] = useState(() => performance.now());
	useEffect(() => {
		if (!on) return;
		sessionStorage.setItem("booted", "1");
		const end = () => setOn(false);
		const done = setTimeout(end, 1300);
		addEventListener("keydown", end, true);
		addEventListener("pointerdown", end, true);
		return () => {
			clearTimeout(done);
			removeEventListener("keydown", end, true);
			removeEventListener("pointerdown", end, true);
		};
	}, [on]);
	return (
		<AnimatePresence>
			{on && (
				<m.div key="boot" className="boot" aria-hidden exit={{ opacity: 0 }} transition={{ duration: 0.2 }}>
					<p>toolsx docs: {model.entries[0].name}</p>
					{log(model, env, now).map(([at, text], index) => (
						<m.p
							key={index}
							initial={{ opacity: 0 }}
							animate={{ opacity: 1 }}
							transition={{ delay: 0.3 + index * STEP, duration: 0.01 }}
						>
							<span>[{(at / 1000).toFixed(3).padStart(8)}]</span> {text}
						</m.p>
					))}
				</m.div>
			)}
		</AnimatePresence>
	);
}
