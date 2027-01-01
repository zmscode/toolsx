// The blocks of one declaration.

import type { Description } from "../lib/describe";
import { Code } from "./Code";
import { Errors } from "./Errors";
import { KindIcon } from "./KindIcon";
import { Members } from "./Members";
import { SourceToggle } from "./Source";

/** Signature, text, errors and example: what a caller needs, in that order. */
export function Body({ of, source = true }: { of: Description; source?: boolean }) {
	return (
		<>
			{of.signature && <Code html={of.signature} />}
			{of.docs && (
				<div className="prose mt-2.5" dangerouslySetInnerHTML={{ __html: of.docs }} />
			)}
			{of.params.length > 0 && (
				<>
					<div className="label">
						<KindIcon kind="parameter" />
						Parameters
					</div>
					<Members items={of.params} kind="parameter" />
				</>
			)}
			{of.failures.length > 0 && (
				<>
					<div className="label">
						<KindIcon kind="errors" />
						Errors
					</div>
					<Errors failures={of.failures} />
				</>
			)}
			{of.example && (
				<>
					<div className="label">Example</div>
					<Code html={of.example} />
				</>
			)}
			{source && of.source && <SourceToggle html={of.source} lines={of.lines} />}
		</>
	);
}
