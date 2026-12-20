// The build half of the Skeleton engine: runs the real Tailwind compiler with Skeleton and a theme
// on the classes the app uses, and keeps what engine.js needs: ordered rules and their variables.
import { createRequire } from 'node:module';
import { readdirSync, readFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parse as parseSvelte } from 'svelte/compiler';
import { resolveStyle, split } from './engine.js';

const enginePath = fileURLToPath(new URL('./engine.js', import.meta.url));

/** @param {import('./index.d.ts').SkeletonOptions} [options] @returns {import('../src/style').StylePlugin} */
export function skeleton(options = {}) {
	const { theme = 'cerberus', css = '', content = ['src'], rem = 16 } = options;
	return {
		name: 'skeleton',
		async load({ root, warn, watch }) {
			const { candidates, used } = scan(content.map((dir) => join(root, dir)), watch);
			const { compile } = createRequire(join(root, 'package.json'))('@tailwindcss/node');
			const compiler = await compile(
				`@import "tailwindcss"; @import "@skeletonlabs/skeleton"; @import "@skeletonlabs/skeleton/themes/${theme}"; ${css}`,
				{ base: root, onDependency: watch }
			);
			const { table, skipped } = makeTable(compiler.build([...candidates]), { theme, rem });

			const known = new Set(table.rules.map((rule) => rule[0]));
			for (const [cls, file] of used) {
				const where = relative(root, file);
				if (skipped.has(cls)) warn(`${where}: "${cls}" has no native equivalent (${skipped.get(cls)}): ignored`);
				else if (!known.has(cls)) warn(`${where}: unknown class "${cls}"`);
				else {
					const problems = new Set();
					for (const element of ['box', 'button']) {
						resolveStyle(table, [cls], element, false, (from, prop) => from === cls && problems.add(prop));
					}
					if (problems.size) warn(`${where}: "${cls}": no native equivalent for ${[...problems].join(', ')}: ignored`);
				}
			}
			return `import { createEngine } from ${JSON.stringify(enginePath)};\nexport default createEngine(${JSON.stringify(table)});\n`;
		}
	};
}

// ── Which classes ────────────────────────────────────────────────────────

/**
 * `used`: class names written in a `class` attribute, with the file (checked, to warn about).
 * `candidates`: those, plus every word of the source, as Tailwind does: what isn't a class compiles to nothing.
 */
export function scan(dirs, watch = (_file) => {}) {
	const candidates = new Set();
	const used = new Map();
	const words = (text) => text.split(/\s+/).filter(Boolean);
	for (const dir of dirs) {
		for (const entry of readdirSync(dir, { recursive: true, withFileTypes: true })) {
			const file = join(entry.parentPath, entry.name);
			if (!entry.isFile() || !/\.(svelte|[jt]s)$/.test(file) || file.includes('node_modules')) continue;
			watch(file);
			const source = readFileSync(file, 'utf8');
			// Not by matching quotes: an apostrophe in a comment would pair with the next string's.
			for (const word of source.split(/[\s"'`]+/)) if (word) candidates.add(word);
			if (!file.endsWith('.svelte')) continue;
			for (const cls of classNames(parseSvelte(source, { modern: true }).fragment)) {
				candidates.add(cls);
				if (!used.has(cls)) used.set(cls, file);
			}
		}
	}
	return { candidates, used };
}

/** Class names in `class="…"`, `class={…}` (string literals, and the keys of `{ name: condition }`) and `class:name`. */
function* classNames(node, inClass = false) {
	if (Array.isArray(node)) {
		for (const child of node) yield* classNames(child, inClass);
	} else if (node && typeof node === 'object') {
		if (node.type === 'ClassDirective') yield node.name;
		const within = inClass || (node.type === 'Attribute' && node.name === 'class');
		if (within) {
			const text =
				node.type === 'Text' ? node.data
				: node.type === 'Literal' ? node.value
				: node.type === 'TemplateElement' ? node.value.cooked
				: node.type === 'Property' && !node.computed && node.key.type === 'Identifier' ? node.key.name
				: null;
			if (typeof text === 'string') yield* text.split(/\s+/).filter(Boolean);
			if (node.type === 'BinaryExpression') return; // a comparison, not a class
			if (node.type === 'ConditionalExpression') {
				yield* classNames([node.consequent, node.alternate], true);
				return;
			}
			if (node.type === 'Property') {
				if (node.key.type !== 'Identifier') yield* classNames(node.key, true);
				return; // its value is a condition
			}
		}
		for (const [key, child] of Object.entries(node)) {
			if (key !== 'parent' && key !== 'loc' && child && typeof child === 'object') yield* classNames(child, within);
		}
	}
}

// ── CSS → table ──────────────────────────────────────────────────────────

/** Nested blocks: `{ head, decls, blocks }`, where `items` keeps declarations and blocks in order. */
export function parseCss(css) {
	css = css.replace(/\/\*[^]*?\*\//g, '');
	let at = 0;
	function block(head) {
		const items = [];
		let start = at;
		let quote = '';
		let depth = 0;
		for (; at < css.length; at++) {
			const c = css[at];
			if (quote) {
				if (c === '\\') at++;
				else if (c === quote) quote = '';
			} else if (c === '\\') at++;
			else if (c === '"' || c === "'") quote = c;
			else if (c === '(') depth++;
			else if (c === ')') depth--;
			else if (depth === 0 && (c === ';' || c === '}')) {
				const text = css.slice(start, at).trim();
				const colon = text.indexOf(':');
				if (text && text[0] !== '@' && colon > 0) items.push([text.slice(0, colon).trim(), text.slice(colon + 1).trim().replace(/\s+/g, ' ')]);
				start = at + 1;
				if (c === '}') return { head, items };
			} else if (depth === 0 && c === '{') {
				const inner = css.slice(start, at).trim().replace(/\s+/g, ' ');
				at++;
				items.push(block(inner));
				start = at + 1;
			}
		}
		return { head, items };
	}
	return block('');
}

const LAYERS = ['theme', 'base', 'components', 'utilities'];

export function makeTable(css, { theme, rem }) {
	/** Variables set on the page's root, by layer (later layers win, unlayered last, as in CSS). */
	const rootVars = [{}, {}, {}, {}, {}];
	/** @type {import('./engine.js').Rule[][]} */
	const layered = [[], [], [], [], []];
	/** Classes whose only rules can't apply natively → why. */
	const skipped = new Map();

	const isRoot = (selector) =>
		split(selector, ',').some((s) => /^(:root|:host|html|body)$/.test(s) || s === `[data-theme='${theme}']` || s === `[data-theme="${theme}"]` || s === `[data-theme=${theme}]`);

	/** What `&…` adds to the element's own conditions; null: never true natively. */
	function narrow(when, suffix) {
		if (suffix === '' || suffix === ':not(*:disabled)') return when;
		if (suffix === ':hover') return { ...when, hover: 1 };
		if (suffix === ':disabled') return { ...when, disabled: 1 };
		if (suffix === '::placeholder') return { ...when, placeholder: 1 };
		const is = [...suffix.matchAll(/:is\((\w+)\)/g)].map((m) => m[1]);
		if (is.length && suffix.replace(/:is\(\w+\)/g, '') === '') return { ...when, on: is };
		return null;
	}

	function media(when, query) {
		if (/prefers-color-scheme:\s*dark/.test(query)) return { ...when, dark: 1 };
		if (/^@media\s*\(hover:\s*hover\)$/.test(query)) return when;
		return null;
	}

	function visit(items, layer, cls, when) {
		let own = [];
		const flushOwn = () => {
			if (cls !== null && own.length) layered[layer].push([cls, when, own]);
			own = [];
		};
		for (const item of items) {
			if (Array.isArray(item)) {
				if (cls !== null) own.push(item);
				continue;
			}
			flushOwn();
			const { head, items: inner } = item;
			const skip = () => {
				if (cls !== null && /margin|padding/.test(JSON.stringify(inner)) && /^(& >|:where\(& >)/.test(head)) skipped.set(cls, 'it styles its children');
			};
			if (head.startsWith('@layer')) visit(inner, Math.max(0, LAYERS.indexOf(head.slice(6).trim())), cls, when);
			else if (head.startsWith('@supports')) {
				if (!/^@supports \(\(-|^@supports not/.test(head)) visit(inner, layer, cls, when); // not the old-browser fallbacks
			} else if (head.startsWith('@media')) {
				const next = media(when, head);
				if (next) visit(inner, layer, cls, next);
				else if (cls === null) for (const name of topClasses(inner)) skipped.set(name, head);
			} else if (head[0] === '@') continue;
			else if (cls === null) {
				if (isRoot(head)) {
					for (const decl of inner) if (Array.isArray(decl) && decl[0].startsWith('--')) rootVars[layer][decl[0]] = decl[1];
				} else if (/^\*:disabled/.test(head)) visit(inner, layer, '*', { ...when, disabled: 1 });
				else {
					for (const selector of split(head, ',')) {
						const match = /^\.((?:\\.|[\w-]|[^\x00-\x7f])+)(.*)$/.exec(selector);
						if (!match) continue;
						const name = unescape(match[1]);
						const next = narrow(when, match[2]);
						if (next) visit(inner, layer, name, next);
						else skipped.set(name, match[2].trim());
					}
				}
			} else {
				const parts = split(head, ',').map((s) => (s[0] === '&' ? narrow(when, s.slice(1).trim()) : null));
				const matching = parts.filter(Boolean);
				if (!matching.length) skip();
				else if (matching.every((m) => m.on)) visit(inner, layer, cls, { ...matching[0], on: matching.flatMap((m) => m.on) });
				else for (const next of matching) visit(inner, layer, cls, next);
			}
		}
		flushOwn();
	}
	visit(parseCss(css).items, 4, null, {});

	const rules = layered.flat();
	for (const [cls] of rules) skipped.delete(cls); // part of it applies

	// Only the variables the rules reach.
	const all = Object.assign({}, ...rootVars);
	const vars = {};
	const need = (text) => {
		for (const [, name] of text.matchAll(/var\(\s*(--[\w-]+)/g)) {
			if (name in vars || !(name in all)) continue;
			vars[name] = all[name];
			need(all[name]);
		}
	};
	for (const [, , decls] of rules) for (const [, value] of decls) need(value);
	return { table: { rem, vars, rules }, skipped };
}

/** `\:` → `:`, `\32 xl` → `2xl`. */
const unescape = (name) =>
	name.replace(/\\([\da-f]{1,6}\s?|.)/gi, (_, c) => (/^[\da-f]/i.test(c) ? String.fromCodePoint(parseInt(c, 16)) : c));

const topClasses = (items) =>
	items.flatMap((item) => (Array.isArray(item) ? [] : item.head[0] === '.' ? [unescape(/^\.((?:\\.|[\w-])+)/.exec(item.head)?.[1] ?? '')] : topClasses(item.items)));

export default skeleton;
