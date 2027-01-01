// Selects the view for the address: the home page, a file, or a declaration.

import type { Model } from "../lib/model";
import { place } from "../lib/place";
import { Declaration } from "./declaration/Declaration";
import { File } from "./File";
import { Lists } from "./Lists";

type Props = { model: Model; path: string; onTag: (tag: string) => void };

export function Page({ model, path, onTag }: Props) {
	if (path.startsWith("~")) return <Lists key={path} model={model} name={path.slice(1)} />;
	if (path.startsWith("src/")) return <File path={path.slice(4)} />;
	const { page, target } = place(model, path);
	return <Declaration key={page} model={model} path={page} target={target} onTag={onTag} />;
}
