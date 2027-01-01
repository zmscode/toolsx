// The pages that the reader marked, and the ones that they opened last. The
// browser holds both.

const MARKS = "docs:marks";
const HISTORY = "docs:history";
const HISTORY_MAX = 50;

const read = (key: string): string[] => JSON.parse(localStorage.getItem(key) ?? "[]");
const save = (key: string, paths: string[]) => localStorage.setItem(key, JSON.stringify(paths));

export const marks = () => read(MARKS);
export const visited = () => read(HISTORY);

/** Adds the mark of a page, or removes it. Returns whether it has one now. */
export function toggleMark(path: string): boolean {
	const old = marks();
	const has = old.includes(path);
	save(MARKS, has ? old.filter((each) => each !== path) : [...old, path]);
	dispatchEvent(new Event("markschange"));
	return !has;
}

export function visit(path: string) {
	save(HISTORY, [path, ...visited().filter((each) => each !== path)].slice(0, HISTORY_MAX));
}
