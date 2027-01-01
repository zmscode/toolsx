// Writes the licenses of the packages that are in the built pages.
import { readdirSync } from "node:fs";

const root = `${import.meta.dir}/..`;
const own = await Bun.file(`${root}/package.json`).json();
// Tailwind and the fonts are dev or style packages, and their text is in the pages too.
const queue = [...Object.keys(own.dependencies), "tailwindcss"];
const texts = new Map<string, string>();

for (let at = 0; at < queue.length; at += 1) {
	const name = queue[at];
	const folder = `${root}/node_modules/${name}`;
	const file = Bun.file(`${folder}/package.json`);
	if (texts.has(name) || !(await file.exists())) continue;
	const manifest = await file.json();
	const license = readdirSync(folder).find((entry) => /^licen[cs]e/i.test(entry));
	const text = license
		? await Bun.file(`${folder}/${license}`).text()
		: `License: ${manifest.license}`;
	texts.set(name, `## ${name} ${manifest.version}\n\n${text.trim()}\n`);
	queue.push(...Object.keys(manifest.dependencies ?? {}));
}

const names = [...texts.keys()].sort();
await Bun.write(
	`${root}/../src/docs/app/LICENSES.txt`,
	names.map((name) => texts.get(name)).join("\n"),
);
