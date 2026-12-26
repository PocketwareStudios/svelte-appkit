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
 *   `scroll` (a column inside a native scroll view), `overlay` (a box drawn above the window's content: a menu or a drawer)
 * - labels: `text`, `button` — their text is all the text nodes inside them, joined
 * - leaves: `input`, `textarea`, `img`, `toggle`, `slider`, `select` (its `options` array crosses as a JSON string)
 * Bare text inside a container becomes a native `label`.
 */
/// <reference path="./style-module.d.ts" />
import { createRenderer } from 'svelte/renderer';
import styleEngine from 'virtual:svelte-appkit/style';
import type { NativeStyle } from './style';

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
	/** What `class` resolves to (see "Styles" below). */
	style: NativeStyle = {};
	/** The style attributes the host has now. */
	sentStyle: Record<string, unknown> = {};

	constructor(
		readonly kind: Kind,
		readonly name = '',
		public data = '',
		id?: number
	) {
		this.id = id ?? RNode.#nextId++;
	}
}

const CONTAINERS = new Set(['root', 'box', 'scroll', 'overlay']);
const LABELS = new Set(['text', 'button']);
const LEAVES = new Set(['input', 'textarea', 'img', 'toggle', 'slider', 'select', 'webview']);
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
// ── Styles ───────────────────────────────────────────────────────────────

const INHERITED = ['color', 'size', 'weight', 'textAlign'] as const;

const isOn = (value: unknown) => value != null && value !== false;

function readClass(node: RNode) {
	const classes = node.attrs.get('class');
	node.style =
		styleEngine && typeof classes === 'string'
			? styleEngine.resolve(classes, nativeKind(node), { disabled: isOn(node.attrs.get('disabled')) })
			: {};
}

/** The attributes `class` gives a node: its own style, and the text style of the boxes around it. */
function styleAttributes(node: RNode): Record<string, unknown> {
	const kind = nativeKind(node);
	const style: Record<string, unknown> = { ...node.style };
	const control = kind === 'button' || kind === 'input' || kind === 'textarea';
	// Controls without a class of their own keep the system's look.
	if (kind === 'text' || kind === 'label' || (control && Object.keys(style).length)) {
		for (let p = node.parent; p; p = p.parent) {
			const inherited: NativeStyle = p.style;
			for (const key of INHERITED) style[key] ??= inherited[key];
		}
	}
	// Drawn by the class instead of the system: background, border and padding replace the bezel.
	if (control && ['background', 'borderWidth', 'padding'].some((key) => style[key] !== undefined)) style.bezel = false;
	// The element's own attributes win.
	for (const key of Object.keys(style)) if (style[key] === undefined || node.attrs.has(key)) delete style[key];
	return style;
}

/** Sends what changed in a node's style, then in the text that inherits from it. */
function sendStyle(node: RNode) {
	if (!styleEngine) return;
	if (node.native && node !== root) {
		const next = styleAttributes(node);
		for (const key of Object.keys(node.sentStyle)) {
			if (!(key in next) && !node.attrs.has(key)) push(['attr', node.id, key, null]);
		}
		for (const [key, value] of Object.entries(next)) {
			if (node.sentStyle[key] !== value) push(['attr', node.id, key, value]);
		}
		node.sentStyle = next;
	}
	if (!isLabel(node)) for (const child of node.children) sendStyle(child);
}

/** `class` or `disabled` changes the style; any other attribute may cover, or uncover, one of its values. */
function attributeChanged(node: RNode, name: string) {
	if (!styleEngine) return;
	if (name === 'class' || (name === 'disabled' && node.attrs.has('class'))) readClass(node);
	else if (!(name in node.style) && !(INHERITED as readonly string[]).includes(name)) return;
	if (node.native) sendStyle(node);
}

/** Sends a node (and its subtree) to the native side, once. */
function ensureNative(node: RNode) {
	if (node.native) return;
	node.native = true;
	push(['create', node.id, nativeKind(node)]);
	if (node.kind === 'text') {
		push(['text', node.id, node.data]);
		sendStyle(node);
		return;
	}
	for (const [name, value] of node.attrs) push(['attr', node.id, name, wire(value)]);
	if (styleEngine) {
		node.sentStyle = styleAttributes(node);
		for (const [key, value] of Object.entries(node.sentStyle)) push(['attr', node.id, key, value]);
	}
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
		node.sentStyle = {};
		push(['release', node.id]);
	}
	for (const child of node.children) release(child);
}

let commandSeq = 0;

/** Sends a one-off command to a native view (a webview's post or eval): an attribute with a fresh `seq`. */
export function sendCommand(node: RNode, command: Record<string, unknown>) {
	if (!node.native) return false;
	push(['attr', node.id, 'command', JSON.stringify({ seq: ++commandSeq, ...command })]);
	return true;
}

/** The element whose `name` attribute is `name` (a webview, for `postToWebView`), if it is on screen. */
export function findByName(name: string, from: RNode = root): RNode | null {
	if (from.attrs.get('name') === name) return from;
	for (const child of from.children) {
		const found = findByName(name, child);
		if (found) return found;
	}
	return null;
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
	if (node.native) sendStyle(node); // moved: it may inherit from other boxes now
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
		if (el.native && name !== 'class') push(['attr', el.id, name, wire(value)]);
		attributeChanged(el, name);
	},
	removeAttribute(el: RNode, name: string) {
		el.attrs.delete(name);
		if (el.native && name !== 'class') push(['attr', el.id, name, null]);
		delete el.sentStyle[name]; // the host lost it with the attribute: the class's value goes out again
		attributeChanged(el, name);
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
		// A box with an `onclick` is tappable: the host only listens for taps on boxes that ask (a tap on a button inside
		// it still goes to the button).
		if (type === 'click' && el.name === 'box') {
			el.attrs.set('clickable', true);
			if (el.native) push(['attr', el.id, 'clickable', wire(true)]);
		}
	},
	removeEventListener(el: RNode, type: string, handler: (event: unknown) => void) {
		const set = el.listeners.get(type);
		set?.delete(handler);
		if (type === 'click' && el.name === 'box' && set?.size === 0) {
			el.attrs.delete('clickable');
			if (el.native) push(['attr', el.id, 'clickable', null]);
		}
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
