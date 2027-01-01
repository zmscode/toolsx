import tailwindcss from "@tailwindcss/vite";
import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";
import ports from "./ports.json" with { type: "json" };

// In `bun dev`, the pages of Zig come from a running `toolsx docs` server.
// In `bun dev`, the pages of Zig come from a running `toolsx docs` server.
declare const process: { env: Record<string, string | undefined> };
const target = process.env.DOCS_SERVER ?? `http://127.0.0.1:${ports.docs}`;
const proxy = Object.fromEntries(
	["/main.wasm", "/sources.tar", "/overview", "/quit"].map((path) => [
		path,
		{ target, changeOrigin: true },
	]),
);

export default defineConfig({
	plugins: [react(), tailwindcss()],
	server: { port: ports.web, proxy },
	// `toolsx` embeds these files, so each one has a fixed name. See src/docs/docs.zig.
	build: {
		outDir: "../src/docs/app",
		emptyOutDir: true,
		assetsInlineLimit: 0,
		rollupOptions: {
			output: { entryFileNames: "app.js", assetFileNames: "[name][extname]" },
		},
	},
});
