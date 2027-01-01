import type { Failure } from "../lib/describe";

const Cause = ({ html }: { html: string }) =>
	html ? (
		<dd className="cause text-sm" dangerouslySetInnerHTML={{ __html: html }} />
	) : (
		<dd className="text-sm italic text-muted">No cause is given.</dd>
	);

/** Each error beside its cause. A row with no name is about all other errors. */
export function Errors({ failures }: { failures: Failure[] }) {
	return (
		<dl className="errors">
			<div className="error-row error-head" aria-hidden>
				<span>Error</span>
				<span>When you get it</span>
			</div>
			{failures.map(({ name, cause }, at) => (
				<div key={at} className="error-row">
					{name ? (
						<dt className="font-semibold text-error" translate="no">
							{name}
						</dt>
					) : (
						<dt className="italic text-muted">other errors</dt>
					)}
					<Cause html={cause} />
				</div>
			))}
		</dl>
	);
}
