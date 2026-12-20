/**
 * Svelte custom renderer for the AppKit host.
 *
 * Svelte asks the renderer synchronously about the tree (parents, siblings, attributes), so the
 * whole tree lives here in JS as plain objects. Native views are created lazily: changes are
 * collected during a tick and sent to Swift in one batch (`__native.apply(ops)`), where each
 * node becomes an AppKit view. Events come back through `__dispatch`.
 *
 * Element kinds (see NativeTree in Sources/SvelteNativeCore/NativeOps.swift):
 * - containers: `root` (the window), `box` (a stack: direction, gap, padding, align, ...),
 *   `scroll` (a column inside a native scroll view)
 * - labels: `text`, `button` — their text is all the text nodes inside them, joined
 * - leaves: `input`, `img`, `toggle`, `slider`, `select` (its `options` array crosses as a JSON string)
 * Bare text inside a container becomes a native `label`.
 */
import { createRenderer } from 'svelte/renderer';

type Kind = 'element' | 'text' | 'comment' | 'fragment';

export type Op =
	| ['create', number, string]
	| ['attr', number, string, unknown]
	| ['text', number, string]
	| ['children', number, number[]]
	| ['release', number];

declare global {
	// Installed by the host (JSRuntime.swift, JSRuntime.kt).
	var __native:
		| { apply(ops: Op[]): void; /** Self-test driver (js/src/selftest.ts). */ test?(command: string, arg: string | number): unknown }
		| undefined;
	// Called by the host when a native view fires an event.
	var __dispatch: (id: number, type: string, payload?: Record<string, unknown>) => void;
}

export class RNode {
	static #nextId = 1;
	readonly id: number;
	parent: RNode | null = null;
	children: RNode[] = [];
	attrs = new Map<string, unknown>();
	listeners = new Map<string, Set<(event: unknown) => void>>();
	/** Created on the native side (and not released since). */
	native = false;

	constructor(
		readonly kind: Kind,
		readonly name = '',
		public data = '',
		id?: number
	) {
		this.id = id ?? RNode.#nextId++;
	}
}

const CONTAINERS = new Set(['root', 'box', 'scroll']);
const LABELS = new Set(['text', 'button']);
const LEAVES = new Set(['input', 'img', 'toggle', 'slider', 'select']);
const warned = new Set<string>();

/** The native kind of an element: unknown tags become boxes (warned once). */
function nativeKind(node: RNode): string {
	if (node.kind === 'text') return 'label';
	if (CONTAINERS.has(node.name) || LABELS.has(node.name) || LEAVES.has(node.name)) return node.name;
	if (!warned.has(node.name)) {
		warned.add(node.name);
		console.warn(`<${node.name}> is not a native element: rendered as <box>`);
	}
	return 'box';
}

const isContainer = (n: RNode) => n.kind === 'element' && CONTAINERS.has(nativeKind(n));
const isLabel = (n: RNode) => n.kind === 'element' && LABELS.has(nativeKind(n));

/** The nearest `text`/`button` ancestor, whose native text includes this node's text. */
function labelOwner(node: RNode): RNode | null {
	for (let p = node.parent; p; p = p.parent) if (isLabel(p)) return p;
	return null;
}

function textContent(node: RNode): string {
	if (node.kind === 'text') return node.data;
	return node.children.map(textContent).join('');
}

// ── Batching ─────────────────────────────────────────────────────────────

let ops: Op[] = [];
const dirtyContainers = new Set<RNode>();
const dirtyLabels = new Set<RNode>();
const detached = new Set<RNode>();
let scheduled = false;

function schedule() {
	if (scheduled) return;
	scheduled = true;
	queueMicrotask(flush);
}

function push(op: Op) {
	ops.push(op);
	schedule();
}

/** Marks what a change under `parent` affects natively. */
function touch(parent: RNode | null) {
	if (!parent) return;
	if (isContainer(parent)) dirtyContainers.add(parent);
	const owner = isLabel(parent) ? parent : labelOwner(parent);
	if (owner) dirtyLabels.add(owner);
	schedule();
}

/** Attribute values cross as scalars: an array (a select's `options`) becomes a JSON string. */
const wire = (value: unknown) => (Array.isArray(value) ? JSON.stringify(value) : value);

/** Sends a node (and its subtree) to the native side, once. */
function ensureNative(node: RNode) {
	if (node.native) return;
	node.native = true;
	push(['create', node.id, nativeKind(node)]);
	if (node.kind === 'text') {
		push(['text', node.id, node.data]);
		return;
	}
	for (const [name, value] of node.attrs) push(['attr', node.id, name, wire(value)]);
	if (isLabel(node)) push(['text', node.id, textContent(node)]);
	else if (isContainer(node)) push(['children', node.id, nativeChildren(node)]);
}

/** The native views of a container, in order: elements and bare text (comments are anchors only). */
function nativeChildren(node: RNode): number[] {
	const ids: number[] = [];
	for (const child of node.children) {
		if (child.kind === 'comment') continue;
		// Whitespace between elements (Svelte keeps it as a " " text node) is not a view.
		if (child.kind === 'text' && !child.data.trim()) continue;
		ensureNative(child);
		ids.push(child.id);
	}
	return ids;
}

function release(node: RNode) {
	if (node.native) {
		node.native = false;
		push(['release', node.id]);
	}
	for (const child of node.children) release(child);
}

export function flush() {
	scheduled = false;
	for (const node of dirtyContainers) {
		if (node.native) push(['children', node.id, nativeChildren(node)]);
	}
	dirtyContainers.clear();
	for (const node of dirtyLabels) {
		if (node.native) push(['text', node.id, textContent(node)]);
	}
	dirtyLabels.clear();
	// Removed and not re-inserted during this tick: free the native views.
	for (const node of detached) if (!node.parent) release(node);
	detached.clear();

	scheduled = false; // the pushes above re-scheduled a flush that has nothing left to do
	if (ops.length === 0) return;
	const batch = ops;
	ops = [];
	if (globalThis.__native) globalThis.__native.apply(batch);
	else console.log('[renderer] no native host, dropping', batch.length, 'ops');
}

// ── Tree ─────────────────────────────────────────────────────────────────

function detach(node: RNode) {
	const parent = node.parent;
	if (!parent) return;
	parent.children.splice(parent.children.indexOf(node), 1);
	node.parent = null;
	touch(parent);
}

function insertOne(parent: RNode, node: RNode, anchor: RNode | null) {
	detach(node);
	const at = anchor ? parent.children.indexOf(anchor) : -1;
	if (at === -1) parent.children.push(node);
	else parent.children.splice(at, 0, node);
	node.parent = parent;
	touch(parent);
}

/** The window's content: id 0 on both sides. */
export const root = new RNode('element', 'root', '', 0);
root.native = true;

const renderer = createRenderer({
	createFragment: () => new RNode('fragment'),
	createElement: (name: string) => new RNode('element', name),
	createText: (data: string) => new RNode('text', '', data),
	createComment: (data: string) => new RNode('comment', '', data),

	getNodeType: (node: RNode) => node.kind,
	getText: (node: RNode) => node.data,
	setText(node: RNode, text: string) {
		node.data = text;
		if (node.native) push(['text', node.id, text]);
		// Bare text in a box: it may turn from whitespace into a view, or back.
		if (node.parent && isContainer(node.parent)) touch(node.parent);
		const owner = labelOwner(node); // text inside a <text>/<button>: its label changes
		if (owner) {
			dirtyLabels.add(owner);
			schedule();
		}
	},

	getAttribute: (el: RNode, name: string) => {
		const v = el.attrs.get(name);
		return v == null ? null : String(v);
	},
	hasAttribute: (el: RNode, name: string) => el.attrs.has(name),
	setAttribute(el: RNode, name: string, value: unknown) {
		el.attrs.set(name, value);
		if (el.native) push(['attr', el.id, name, wire(value)]);
	},
	removeAttribute(el: RNode, name: string) {
		el.attrs.delete(name);
		if (el.native) push(['attr', el.id, name, null]);
	},

	getFirstChild: (node: RNode) => node.children[0] ?? null,
	getLastChild: (node: RNode) => node.children.at(-1) ?? null,
	getNextSibling(node: RNode) {
		const siblings = node.parent?.children;
		if (!siblings) return null;
		return siblings[siblings.indexOf(node) + 1] ?? null;
	},
	getParent: (node: RNode) => node.parent,

	insert(parent: RNode, node: RNode, anchor: RNode | null) {
		if (node.kind === 'fragment') {
			for (const child of [...node.children]) insertOne(parent, child, anchor);
		} else insertOne(parent, node, anchor);
	},
	remove(node: RNode) {
		detach(node);
		detached.add(node);
	},

	addEventListener(el: RNode, type: string, handler: (event: unknown) => void) {
		let set = el.listeners.get(type);
		if (!set) el.listeners.set(type, (set = new Set()));
		set.add(handler);
	},
	removeEventListener(el: RNode, type: string, handler: (event: unknown) => void) {
		el.listeners.get(type)?.delete(handler);
	}
});

export default renderer;

// ── Events from native views ─────────────────────────────────────────────

const byId = (id: number, from: RNode = root): RNode | null => {
	if (from.id === id) return from;
	for (const child of from.children) {
		const found = byId(id, child);
		if (found) return found;
	}
	return null;
};

/** The event object handlers receive: `event.target.value` for inputs, like the DOM. */
export type NativeEvent = {
	type: string;
	target: { id: number; value?: string };
	currentTarget: { id: number; value?: string };
	preventDefault(): void;
	stopPropagation(): void;
};

globalThis.__dispatch = (id, type, payload = {}) => {
	const node = byId(id);
	const handlers = node?.listeners.get(type);
	if (!node || !handlers?.size) return;
	const target = { id, ...payload };
	const event: NativeEvent = {
		type,
		target,
		currentTarget: target,
		preventDefault() {},
		stopPropagation() {}
	};
	for (const handler of [...handlers]) handler(event);
};
