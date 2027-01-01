// How far down the page the reader is, as `less` shows it.

import { type MotionValue, useMotionValueEvent, useTransform } from "motion/react";
import * as m from "motion/react-m";
import { useState } from "react";

export function Meter({ value }: { value: MotionValue<number> }) {
	const [percent, setPercent] = useState(0);
	useMotionValueEvent(value, "change", (latest) => setPercent(Math.round(latest * 100)));
	const filled = useTransform(value, [0, 1], ["inset(0% 100% 0% 0%)", "inset(0% 0% 0% 0%)"]);
	return (
		<span className="meter reader-extra" aria-hidden>
			<span>
				<m.i style={{ clipPath: filled }} />
			</span>
			{percent}%
		</span>
	);
}
