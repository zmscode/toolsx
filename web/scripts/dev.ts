// `bun dev`: starts the docs server of a project, when none runs, and then Vite.
// DOCS_PROJECT names the project. DOCS_SERVER names a server that runs already.
// The ports are in ports.json.
import { resolve } from "node:path";
import ports from "../ports.json";

const server = process.env.DOCS_SERVER ?? `http://127.0.0.1:${ports.docs}`;
const project = resolve(process.env.DOCS_PROJECT ?? `${import.meta.dir}/../../../stdx`);

const web = resolve(import.meta.dir, "..");

const answers = () =>
	fetch(`${server}/main.wasm`).then(
		(r) => r.ok,
		() => false,
	);

if (!process.env.DOCS_SERVER && !(await answers())) {
	console.log(`Starting the docs server of ${project}`);
	const docs = Bun.spawn(["toolsx", "docs", "--no-open-browser", `--port=${ports.docs}`], {
		cwd: project,
		stdio: ["ignore", "inherit", "inherit"],
	});
	process.on("exit", () => docs.kill());
	// The first build of the pages takes a while.
	while (!(await answers())) {
		if (docs.exitCode !== null) {
			console.error("The docs server did not start.");
			process.exit(1);
		}
		await Bun.sleep(200);
	}
}

const vite = Bun.spawn(["bunx", "--bun", "vite", ...process.argv.slice(2)], {
	cwd: web,
	stdio: ["inherit", "inherit", "inherit"],
});
for (const signal of ["SIGINT", "SIGTERM"] as const) {
	process.on(signal, () => {
		vite.kill();
		process.exit(0);
	});
}
process.exit(await vite.exited);
