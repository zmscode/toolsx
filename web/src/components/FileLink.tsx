export function FileLink({ file, line }: { file: string; line?: string }) {
	return (
		<a className="file-link" href={`#src/${file}`} data-go>
			{file.split("/").pop()}
			{line && `:${line}`}
		</a>
	);
}
