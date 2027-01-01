// The commands of the terminal, kept for the next visit. The newest is the last.

export type Past = { line: string; cwd: string; at: number };

const KEY = "docs:commands";
const PAST_MAX = 500;

export function past(): Past[] {
	try {
		return JSON.parse(localStorage.getItem(KEY) ?? "[]");
	} catch {
		return [];
	}
}

export function keep(line: string, cwd: string) {
	const next = [...past(), { line, cwd, at: Date.now() }].slice(-PAST_MAX);
	localStorage.setItem(KEY, JSON.stringify(next));
}

/** Each line once, newest first, that has the letters of `query` in their order. */
export function matches(query: string): Past[] {
	const seen = new Set<string>();
	const wanted = query.toLowerCase().replaceAll(" ", "");
	return past()
		.reverse()
		.filter(({ line }) => {
			if (seen.has(line)) return false;
			seen.add(line);
			let at = 0;
			for (const letter of line.toLowerCase()) if (letter === wanted[at]) at++;
			return at === wanted.length;
		});
}

export function ago(at: number) {
	const seconds = Math.max(0, Math.round((Date.now() - at) / 1000));
	if (seconds < 60) return `${seconds}s`;
	if (seconds < 3600) return `${Math.floor(seconds / 60)}m`;
	if (seconds < 86400) return `${Math.floor(seconds / 3600)}h`;
	return `${Math.floor(seconds / 86400)}d`;
}
