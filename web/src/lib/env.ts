// What `toolsx docs` tells about the computer. The dev server has no `/env.json`.

import { useEffect, useState } from "react";

export type Env = { user: string; zig: string; branch: string; dir: string };

const NONE: Env = { user: "guest", zig: "", branch: "", dir: "" };
let env = NONE;
export const ready: Promise<void> = fetch("env.json")
	.then((response) => (response.ok ? response.json() : NONE))
	.then((found: Env) => void (env = { ...found, user: found.user || NONE.user }))
	.catch(() => {});

export const readEnv = () => env;

export function useEnv() {
	const [found, setFound] = useState(env);
	useEffect(() => void ready.then(() => setFound(env)), []);
	return found;
}
