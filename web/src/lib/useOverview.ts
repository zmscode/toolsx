import { useEffect, useState } from "react";
import type { Entry, Model } from "./model";

/** The overview of a module of the project, which is `<name>/<name>.md` in its sources. */
export function useOverview(model: Model, item: Entry | undefined) {
	const [found, setFound] = useState<{ path: string; text: string } | null>(null);
	useEffect(() => {
		// A module of a dependency can have the same name as one of the project.
		const own = item?.path.split(".");
		if (item?.kind !== "module" || own?.length !== 2 || own[0] !== model.entries[0].name)
			return;
		let stale = false;
		fetch(`/overview/${item.name}.md`).then(async (answer) => {
			if (answer.ok && !stale) setFound({ path: item.path, text: await answer.text() });
		});
		return () => {
			stale = true;
		};
	}, [model, item]);
	return found && found.path === item?.path ? found.text : null;
}
