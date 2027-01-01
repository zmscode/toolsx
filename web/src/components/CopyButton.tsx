import { useState } from "react";

export function CopyButton({ value }: { value: string }) {
	const [done, setDone] = useState(false);
	const copy = async () => {
		await navigator.clipboard.writeText(value);
		setDone(true);
		setTimeout(() => setDone(false), 1500);
	};
	return (
		<button onClick={copy} className="copy">
			[{done ? "copied" : "copy"}]
		</button>
	);
}
