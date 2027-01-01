// The `main.wasm` of Zig, which parses the sources and answers questions about
// them. Each answer is a view of its memory, so this copies it at once.

export type Kind = "module" | "type" | "function" | "constant" | "errors";

type Wasm = Record<string, (...args: any[]) => any> & { memory: WebAssembly.Memory };

const decoder = new TextDecoder();
const encoder = new TextEncoder();
const CATEGORY = { function: 3, errorSet: 5, alias: 7, typeFunction: 10 };
let wasm: Wasm;

const bytes = (ptr: number, len: number) => new Uint8Array(wasm.memory.buffer, ptr, len);
const split = (packed: bigint) => [Number(packed & 0xffffffffn), Number(packed >> 32n)] as const;

function text(packed: bigint): string {
	const [ptr, len] = split(packed);
	return len === 0 ? "" : decoder.decode(bytes(ptr, len));
}

function list32(packed: bigint): number[] {
	const [ptr, len] = split(packed);
	return len === 0 ? [] : Array.from(new Uint32Array(wasm.memory.buffer, ptr, len));
}

function list64(packed: bigint): bigint[] {
	const [ptr, len] = split(packed);
	return len === 0 ? [] : Array.from(new BigUint64Array(wasm.memory.buffer, ptr, len));
}

export async function load(): Promise<void> {
	const [module, sources] = await Promise.all([fetch("/main.wasm"), fetch("/sources.tar")]);
	if (!module.ok || !sources.ok) {
		throw new Error("No answer from the docs server. Run `toolsx docs --no-open-browser`.");
	}
	const log = (level: number, ptr: number, len: number) => {
		if (level === 0) console.error(decoder.decode(bytes(ptr, len)));
	};
	const source = await WebAssembly.instantiate(await module.arrayBuffer(), { js: { log } });
	wasm = source.instance.exports as unknown as Wasm;
	const tar = new Uint8Array(await sources.arrayBuffer());
	const ptr = wasm.alloc(tar.length);
	bytes(ptr, tar.length).set(tar);
	wasm.unpack(ptr, tar.length);
}

function input(value: string) {
	const encoded = encoder.encode(value);
	const ptr = wasm.set_input_string(encoded.length);
	bytes(ptr, encoded.length).set(encoded);
}

export function find(path: string): number | null {
	input(path);
	const index = wasm.find_decl();
	return index === -1 ? null : index;
}

export function findFile(path: string): number | null {
	input(path);
	const index = wasm.find_file_root();
	return index === -1 ? null : index;
}

/** The declaration behind each `const a = b`, and its category. */
export function resolve(start: number) {
	let index = start;
	let category: number = wasm.categorize_decl(index, 0);
	for (let hops = 0; category === CATEGORY.alias && hops < 8; hops += 1) {
		index = wasm.get_aliasee();
		category = wasm.categorize_decl(index, 0);
	}
	return { index, category };
}

export function kindOf(category: number): Kind {
	if (category === CATEGORY.function) return "function";
	if (category === CATEGORY.errorSet) return "errors";
	if (category === 0) return "module";
	return [1, 8, 9, 10].includes(category) ? "type" : "constant";
}

export function roots() {
	const found: { name: string; index: number }[] = [];
	for (let at = 0; ; at += 1) {
		const name = text(wasm.module_name(at));
		if (!name) return found;
		if (name !== "std") found.push({ name, index: wasm.find_module_root(at) });
	}
}

export const name = (index: number) => text(wasm.decl_name(index));
export const fqn = (index: number) => text(wasm.decl_fqn(index));
export const file = (index: number) => text(wasm.decl_file_path(index));
export const docs = (index: number, short = false) => text(wasm.decl_docs_html(index, short));
export const signature = (index: number) => text(wasm.decl_fn_proto_html(index, false));
export const source = (index: number) => text(wasm.decl_source_html(index));
export const lineNumbers = (index: number) => text(wasm.decl_line_numbers_html(index));
export const example = (index: number) => text(wasm.decl_doctest_html(index));

export function members(index: number, category: number): number[] {
	return list32(
		category === CATEGORY.typeFunction
			? wasm.type_fn_members(index, false)
			: wasm.namespace_members(index, false),
	);
}

export const fields = (index: number) =>
	list32(wasm.decl_fields(index)).map((node) => text(wasm.decl_field_html(index, node)));

export function params(index: number, category: number) {
	if (category !== CATEGORY.function && category !== CATEGORY.typeFunction) return [];
	return list32(wasm.decl_params(index)).map((node) => text(wasm.decl_param_html(index, node)));
}

export function errors(index: number, category: number): string[] {
	let base = index;
	let list: bigint[] = [];
	if (category === CATEGORY.errorSet) {
		list = list64(wasm.decl_error_set(index));
	} else if (category === CATEGORY.function) {
		const node = wasm.fn_error_set(index);
		if (node === 0) return [];
		base = wasm.fn_error_set_decl(index, node);
		list = list64(wasm.error_set_node_list(index, node));
	}
	return list.map((error) => text(wasm.error_html(base, error)));
}
