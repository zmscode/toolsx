/** Stops the server of `toolsx docs`, then closes the tab. */
export async function quit() {
	const headers = { "x-stdx-docs": "quit" };
	const answer = await fetch("/quit", { method: "POST", headers }).catch(() => null);
	// A browser can refuse to close a tab that a script did not open.
	window.close();
	const text = answer?.ok ? "The docs server stopped." : "The docs server does not answer.";
	const note = document.createElement("p");
	note.className = "grid h-screen place-items-center text-muted";
	note.textContent = `${text} You can close this tab.`;
	document.body.replaceChildren(note);
}
