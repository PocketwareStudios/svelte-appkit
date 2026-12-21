// The runtime half of the Skeleton engine: resolves a class list against the table made at build
// time (index.js). It is a small CSS evaluator: the cascade among an element's own classes, var(),
// calc(), light-dark(), color-mix() and oklch(). No DOM, no selectors beyond the element itself.

/**
 * @typedef {{ dark?: 1, hover?: 1, disabled?: 1, placeholder?: 1, on?: string[] }} When
 * @typedef {[cls: string, when: When, decls: [prop: string, value: string][]]} Rule
 * @typedef {{ rem: number, vars: Record<string, string>, rules: Rule[] }} Table
 * @typedef {{ dark: boolean, hover: boolean, disabled: boolean, element: string }} State
 */

// ── Values ───────────────────────────────────────────────────────────────

/** Splits at top-level separators (outside parentheses). */
export function split(text, separator) {
	const parts = [];
	let depth = 0;
	let start = 0;
	for (let i = 0; i < text.length; i++) {
		const c = text[i];
		if (c === '(') depth++;
		else if (c === ')') depth--;
		else if (depth === 0 && (separator === ' ' ? /\s/.test(c) : c === separator)) {
			parts.push(text.slice(start, i));
			start = i + 1;
		}
	}
	parts.push(text.slice(start));
	return parts.map((p) => p.trim()).filter((p, _, all) => separator !== ' ' || p || all.length === 1);
}

/** The text inside the parenthesis opening at `open`, and the index after its end. */
function inside(text, open) {
	let depth = 0;
	for (let i = open; i < text.length; i++) {
		if (text[i] === '(') depth++;
		else if (text[i] === ')' && --depth === 0) return [text.slice(open + 1, i), i + 1];
	}
	return [text.slice(open + 1), text.length];
}

/** Replaces every var(). Null when a variable without fallback is missing or cyclic, as in CSS. */
export function substitute(text, lookup, seen = new Set()) {
	for (let at = text.indexOf('var('); at !== -1; at = text.indexOf('var(')) {
		const [args, end] = inside(text, at + 3);
		const comma = args.indexOf(',');
		const name = (comma === -1 ? args : args.slice(0, comma)).trim();
		let value = null;
		if (!seen.has(name)) {
			const raw = lookup(name);
			if (raw != null) value = substitute(raw, lookup, new Set(seen).add(name));
		}
		if (value == null && comma !== -1) value = substitute(args.slice(comma + 1), lookup, seen);
		if (value == null) return null;
		text = text.slice(0, at) + value + text.slice(end);
	}
	return text.trim();
}

/** A number or a length, in points: `{ value, unit: '' | 'px' | '%' }`. Null when it isn't one. */
export function measure(text, rem) {
	const tokens = text.match(/(?:\d*\.)?\d+(?:e[-+]?\d+)?(?:[a-z]+|%)?|infinity|calc|[-+*/()]|\S/gi) ?? [];
	let at = 0;
	const fail = () => {
		throw new SyntaxError(text);
	};
	const combine = (a, b, sign) => {
		if (a.unit !== b.unit && a.value !== 0 && b.value !== 0) fail();
		return { value: a.value + sign * b.value, unit: a.unit || b.unit };
	};
	function sum() {
		let left = product();
		while (tokens[at] === '+' || tokens[at] === '-') {
			const sign = tokens[at++] === '-' ? -1 : 1;
			left = combine(left, product(), sign);
		}
		return left;
	}
	function product() {
		let left = factor();
		while (tokens[at] === '*' || tokens[at] === '/') {
			const times = tokens[at++] === '*';
			const right = factor();
			if (times ? left.unit && right.unit : right.unit) fail();
			left = { value: times ? left.value * right.value : left.value / right.value, unit: left.unit || right.unit };
		}
		return left;
	}
	function factor() {
		const token = tokens[at++] ?? fail();
		if (token === '-') {
			const { value, unit } = factor();
			return { value: -value, unit };
		}
		if (token === '+') return factor();
		if (token === 'calc') return factor();
		if (token === '(') {
			const value = sum();
			if (tokens[at++] !== ')') fail();
			return value;
		}
		if (token === 'infinity') return { value: 1e6, unit: '' };
		const [, digits, unit] = /^([\d.]+(?:e[-+]?\d+)?)([a-z]+|%)?$/i.exec(token) ?? fail();
		if (unit === 'rem') return { value: Number(digits) * rem, unit: 'px' };
		if (unit && unit !== 'px' && unit !== '%') fail();
		return { value: Number(digits), unit: unit ?? '' };
	}
	try {
		const result = sum();
		return at === tokens.length ? result : null;
	} catch (e) {
		if (e instanceof SyntaxError) return null;
		throw e;
	}
}

// Colors are [r, g, b, alpha], linear-light sRGB (unclamped), so mixing can go through OKLab.

const toLinear = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
const toGamma = (c) => (c <= 0.0031308 ? 12.92 * c : 1.055 * c ** (1 / 2.4) - 0.055);

function fromOklab(L, a, b, alpha) {
	const l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3;
	const m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3;
	const s = (L - 0.0894841775 * a - 1.291485548 * b) ** 3;
	return [
		4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
		-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
		-0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s,
		alpha
	];
}

function toOklab([r, g, b, alpha]) {
	const l = Math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
	const m = Math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
	const s = Math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
	return [
		0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
		1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
		0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s,
		alpha
	];
}

function hexColor(hex) {
	if (hex.length < 5) hex = hex.replace(/./g, '$&$&');
	if (!/^(?:[\da-f]{6}|[\da-f]{8})$/i.test(hex)) return null;
	const at = (i) => parseInt(hex.slice(i, i + 2), 16) / 255;
	return [toLinear(at(0)), toLinear(at(2)), toLinear(at(4)), hex.length === 8 ? at(6) : 1];
}

/** A component: `50%` of `full`, a plain number, or `none`. */
const component = (text, full) =>
	text === 'none' ? 0 : text.endsWith('%') ? (parseFloat(text) / 100) * full : parseFloat(text);

export function color(text, dark) {
	text = text.trim();
	if (text[0] === '#') return hexColor(text.slice(1));
	if (text === 'transparent') return [0, 0, 0, 0];
	if (text === 'black') return [0, 0, 0, 1];
	if (text === 'white') return [1, 1, 1, 1];
	const open = text.indexOf('(');
	if (open === -1 || !text.endsWith(')')) return null;
	const body = inside(text, open)[0];
	const name = text.slice(0, open);
	if (name === 'light-dark') return color(split(body, ',')[dark ? 1 : 0] ?? '', dark);
	if (name === 'color-mix') {
		const [method, ...rest] = split(body, ',');
		const sides = rest.map((side) => {
			const share = /(?:^|\s)([\d.]+)%(?:\s|$)/.exec(side.replace(/\([^]*\)/, (s) => ' '.repeat(s.length)));
			const bare = share ? side.slice(0, share.index) + ' ' + side.slice(share.index + share[0].length) : side;
			return { color: color(bare, dark), share: share ? Number(share[1]) / 100 : null };
		});
		if (sides.length !== 2 || !sides[0].color || !sides[1].color) return null;
		let [p, q] = [sides[0].share, sides[1].share];
		p ??= q == null ? 0.5 : 1 - q;
		q ??= 1 - p;
		const total = p + q;
		if (!total) return null;
		const oklab = /\bok(lab|lch)\b/.test(method);
		const space = (c) => (oklab ? toOklab(c) : [...c.slice(0, 3).map((v) => toGamma(Math.max(0, v))), c[3]]);
		const [a, b] = [space(sides[0].color), space(sides[1].color)];
		const alpha = (a[3] * p + b[3] * q) / total;
		// Premultiplied, as in CSS: mixing with `transparent` only fades the color.
		const mix = (i) => (alpha ? (a[i] * a[3] * p + b[i] * b[3] * q) / total / alpha : 0);
		const scaled = alpha * Math.min(1, total);
		return oklab
			? fromOklab(mix(0), mix(1), mix(2), scaled)
			: [toLinear(mix(0)), toLinear(mix(1)), toLinear(mix(2)), scaled];
	}
	const [channels, slash] = split(body, '/');
	const [x, y, z, w] = channels.split(/[\s,]+/);
	if (z === undefined) return null;
	const alpha = component(slash ?? w ?? '1', 1);
	let result = null;
	if (name === 'oklch') {
		const hue = (component(z.replace(/deg$/, ''), 360) * Math.PI) / 180;
		const chroma = component(y, 0.4);
		result = fromOklab(component(x, 1), chroma * Math.cos(hue), chroma * Math.sin(hue), alpha);
	} else if (name === 'oklab') result = fromOklab(component(x, 1), component(y, 0.4), component(z, 0.4), alpha);
	else if (name === 'rgb' || name === 'rgba') result = [...[x, y, z].map((c) => toLinear(component(c, 255) / 255)), alpha];
	return result?.every(Number.isFinite) ? result : null;
}

export function toHex([r, g, b, alpha], brightness = 1) {
	const byte = (v) => Math.round(Math.min(1, Math.max(0, v)) * 255 + 1e-6).toString(16).padStart(2, '0');
	const channel = (v) => byte(Math.min(1, toGamma(Math.min(1, Math.max(0, v)))) * brightness);
	return `#${channel(r)}${channel(g)}${channel(b)}${alpha < 1 ? byte(alpha) : ''}`;
}

// ── Properties ───────────────────────────────────────────────────────────

const ALIGN = { 'flex-start': 'start', start: 'start', center: 'center', 'flex-end': 'end', end: 'end', stretch: 'fill' };
const JUSTIFY = { 'flex-start': 'start', start: 'start', center: 'center', 'flex-end': 'end', end: 'end', 'space-between': 'between' };
const TEXT_ALIGN = { left: 'start', start: 'start', center: 'center', right: 'end', end: 'end' };
const SIDES = { top: [0], right: [1], bottom: [2], left: [3], block: [0, 2], inline: [1, 3], 'inline-start': [3], 'inline-end': [1], 'block-start': [0], 'block-end': [2] };

/** No native effect, and no visible loss worth a warning (or their default value). */
const IGNORED =
	/^(--|transition|animation|outline|line-height|letter-spacing|word-spacing|font-(family|style|stretch|kerning|feature|variation)|text-(decoration|shadow|rendering|transform$)|white-space|hyphens|border-style|cursor|user-select|-webkit-|-moz-|appearance|corner-|box-sizing|will-change|pointer-events|scrollbar|accent-color|flex-shrink|overflow-wrap|word-break)/;

const points = (px) => Math.round(px * 100) / 100;
const weightName = (n) => (n >= 700 ? 'bold' : n >= 600 ? 'semibold' : n >= 500 ? 'medium' : 'regular');

/**
 * One state of an element (light or dark, hovered or not). `report(cls, prop, value)` hears about
 * what has no native equivalent: the build turns it into warnings.
 * @param {Table} table @param {string[]} classes @param {State} state
 */
export function compute(table, classes, state, report = undefined) {
	const wanted = new Set(classes).add('*');
	const own = new Map();
	const decls = [];
	for (const [cls, when, body] of table.rules) {
		if (!wanted.has(cls)) continue;
		if ((when.dark && !state.dark) || (when.hover && !state.hover) || (when.disabled && !state.disabled)) continue;
		if (when.on && !when.on.includes(state.element)) continue;
		for (const [prop, value] of body) {
			if (prop.startsWith('--') && !when.placeholder) own.set(prop, value);
			else decls.push([cls, when.placeholder ? `::placeholder ${prop}` : prop, value]);
		}
	}
	const lookup = (name) => own.get(name) ?? table.vars[name];
	/** @type {Record<string, any>} */
	const out = {};
	let padding = null;

	for (const [cls, prop, raw] of decls) {
		if (prop === 'box-shadow') {
			// Only rings: `[inset] 0 0 0 <width> <color>`, drawn as a border.
			if (own.has('--tw-shadow')) report?.(cls, prop, raw);
			const ring = own.has('--tw-ring-shadow') ? substitute('var(--tw-ring-shadow)', lookup) : null;
			const parts = ring ? split(ring.replace(/^inset\s+/, ''), ' ') : [];
			const width = parts.length >= 5 ? measure(parts[3], table.rem) : null;
			const ringColor = width && color(parts.slice(4).join(' '), state.dark);
			if (ringColor) {
				out.borderWidth = points(width.value);
				out.borderColor = ringColor;
			}
			continue;
		}
		const value = substitute(raw, lookup)?.replace(/\s*!important$/, '');
		if (value == null || value === '' || /^(inherit|initial|unset|revert|auto|normal)$/.test(value)) continue;
		const unsupported = () => report?.(cls, prop, value);
		const length = (text = value) => {
			const m = measure(text, table.rem);
			if (m && (m.unit === 'px' || m.value === 0)) return points(m.value);
			unsupported();
			return undefined;
		};
		const set = (key, v) => {
			if (v !== undefined) out[key] = v;
		};
		const paint = (key, text = value) => {
			const c = color(text, state.dark);
			if (c) out[key] = c;
			else if (!/^currentcolor$/i.test(text)) unsupported();
		};

		if (prop.startsWith('padding')) {
			const sides = prop === 'padding' ? [0, 1, 2, 3] : SIDES[prop.slice(8)];
			const values = split(value, ' ').map((v) => length(v));
			if (!sides || values.includes(undefined)) continue;
			padding ??= [0, 0, 0, 0];
			const [a, b = a, c = a, d = b] = values;
			if (prop === 'padding') padding = [a, b, c, d];
			else if (sides.length === 2) [padding[sides[0]], padding[sides[1]]] = [a, b];
			else padding[sides[0]] = a;
			continue;
		}
		switch (prop) {
			case 'display':
				if (/^(inline-)?flex$/.test(value)) out.flex = true;
				else if (!/^(inline-)?block$|^inline$/.test(value)) unsupported();
				break;
			case 'flex-direction':
				if (value === 'row' || value === 'column') out.direction = value;
				else unsupported();
				break;
			case 'align-items': ALIGN[value] ? (out.align = ALIGN[value]) : unsupported(); break;
			case 'justify-content': JUSTIFY[value] ? (out.justify = JUSTIFY[value]) : unsupported(); break;
			case 'text-align': TEXT_ALIGN[value] ? (out.textAlign = TEXT_ALIGN[value]) : unsupported(); break;
			case 'gap': set('gap', length(split(value, ' ')[0])); break;
			case 'flex-grow':
			case 'flex': out.grow = parseFloat(value) > 0; break;
			case 'width':
			case 'height':
				// 100%: what a child of a column does anyway (in a row, use `grow`).
				if (value !== '100%') set(prop, length());
				break;
			case 'background-color': paint('background'); break;
			case 'color': paint('color'); break;
			case 'border-color': paint('borderColor'); break;
			case 'border-width': set('borderWidth', length()); break;
			case 'border-radius': {
				const radius = length();
				if (radius !== undefined) out.radius = Math.min(radius, 9999);
				break;
			}
			case 'opacity': {
				const m = measure(value, table.rem);
				if (m) out.opacity = points(m.unit === '%' ? m.value / 100 : m.value);
				break;
			}
			case 'font-size': set('size', length()); break;
			case 'font-weight': out.weight = weightName(value === 'bold' ? 700 : Number(value) || 400); break;
			case 'filter': {
				const brightness = /^brightness\((.+)\)$/.exec(value);
				const m = brightness && measure(brightness[1], table.rem);
				if (m && state.hover) out.brightness = m.unit === '%' ? m.value / 100 : m.value;
				else unsupported();
				break;
			}
			case '::placeholder color': paint('placeholderColor'); break;
			default:
				if (!IGNORED.test(prop) && !prop.startsWith('::')) unsupported();
		}
	}
	if (padding) out.padding = padding.every((p) => p === padding[0]) ? padding[0] : padding.join(' ');
	return out;
}

const COLORS = ['background', 'color', 'borderColor', 'placeholderColor'];
const LAYOUT = ['direction', 'align', 'justify', 'gap'];

/** Light and dark in one color, for the host to choose from. */
const pair = (light, dark) => (light === dark ? light : `light-dark(${light}, ${dark})`);

/** @param {Table} table @returns {import('../src/style').StyleEngine} */
export function createEngine(table) {
	const cache = new Map();
	return {
		resolve(classes, element, { disabled }) {
			const key = `${element}|${disabled}|${classes}`;
			let style = cache.get(key);
			if (!style) cache.set(key, (style = resolveStyle(table, classes.split(/\s+/).filter(Boolean), element, disabled)));
			return style;
		}
	};
}

export function resolveStyle(table, classes, element, disabled, report = undefined) {
	if (!classes.length) return {};
	const at = (dark, hover) => compute(table, classes, { dark, hover, disabled, element }, report);
	const light = at(false, false);
	const dark = at(true, false);
	const { flex, brightness: _, ...style } = light;
	for (const key of COLORS) {
		if (light[key] || dark[key]) style[key] = pair(toHex(light[key] ?? [0, 0, 0, 0]), toHex(dark[key] ?? [0, 0, 0, 0]));
	}
	// A border without a color of its own has the text's (currentcolor).
	if (style.borderWidth && !style.borderColor && style.color) style.borderColor = style.color;
	if (flex) style.direction ??= 'row';
	const container = element !== 'text' && element !== 'button' && element !== 'input' && element !== 'img';
	if (!container) for (const key of LAYOUT) delete style[key];
	if (element === 'button' && !disabled) {
		const [over, overDark] = [at(false, true), at(true, true)];
		if (over.background || overDark.background) {
			const hover = pair(
				toHex(over.background ?? [0, 0, 0, 0], over.brightness),
				toHex(overDark.background ?? [0, 0, 0, 0], overDark.brightness)
			);
			if (hover !== style.background) style.hoverBackground = hover;
		}
	}
	return style;
}
