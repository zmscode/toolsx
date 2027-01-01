// The page of one source file.

import { Source } from "../components/Source";
import * as zig from "../lib/zig";

export function File({ path }: { path: string }) {
	const index = zig.findFile(path);
	if (index === null) return <p className="text-muted">No such file.</p>;
	return (
		<>
			<h1 className="mb-4 break-all font-mono text-lg">{path}</h1>
			<Source html={zig.source(index)} lines={zig.lineNumbers(index)} />
		</>
	);
}
