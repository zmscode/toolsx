// The reader comes in as a screen that a beam draws from the top, and leaves as a
// screen that goes off.

import { useIsPresent } from "motion/react";
import * as m from "motion/react-m";
import type { ComponentProps } from "react";
import { reduced } from "../lib/motion";
import { Reader } from "../reader/Reader";

const SWEEP = { duration: 0.45, ease: [0.3, 0.7, 0.2, 1] } as const;

export function ReaderScreen(props: Omit<ComponentProps<typeof Reader>, "live">) {
	// While it goes off, it does not take the keys.
	const live = useIsPresent();
	const still = reduced();
	return (
		<m.div
			className="reader-screen"
			initial={still ? false : { clipPath: "inset(0% 0% 100% 0%)" }}
			animate={{ clipPath: "inset(0% 0% 0% 0%)" }}
			exit={still ? undefined : { clipPath: "inset(50% 0% 50% 0%)", transition: { duration: 0.2, ease: "easeIn" } }}
			transition={SWEEP}
		>
			<Reader {...props} live={live} />
			{!still && (
				<m.i
					aria-hidden
					className="beam"
					initial={{ y: "-100%" }}
					animate={{ y: "0%", opacity: [1, 1, 0] }}
					transition={{ ...SWEEP, opacity: { duration: 0.6, times: [0, 0.7, 1] } }}
				/>
			)}
		</m.div>
	);
}
