// The tags of a declaration, which open the search.

export function Tags({ tags, onTag }: { tags: string[]; onTag: (tag: string) => void }) {
	return (
		<div className="flex flex-wrap gap-2">
			{tags.map((tag) => (
				<button
					key={tag}
					onClick={() => onTag(`#${tag}`)}
					className="word"
				>
					#{tag}
				</button>
			))}
		</div>
	);
}
