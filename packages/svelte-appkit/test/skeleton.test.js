// The Skeleton engine against the real Tailwind compiler, Skeleton and its cerberus theme.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { mkdtempSync, mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { color, createEngine, measure, substitute, toHex } from '../skeleton/engine.js';
import { makeTable, scan, skeleton } from '../skeleton/index.js';

const root = fileURLToPath(new URL('..', import.meta.url));
const { compile } = createRequire(join(root, 'package.json'))('@tailwindcss/node');
const compiler = await compile(
	'@import "tailwindcss"; @import "@skeletonlabs/skeleton"; @import "@skeletonlabs/skeleton/themes/cerberus";',
	{ base: root, onDependency() {} }
);

/** Resolves `classes` as the app would. */
function resolve(classes, element = 'box', disabled = false, rem = 16) {
	const { table } = makeTable(compiler.build(classes.split(' ')), { theme: 'cerberus', rem });
	return createEngine(table).resolve(classes, element, { disabled });
}

test('layout utilities', () => {
	assert.deepEqual(resolve('flex flex-col items-center justify-between gap-2 p-4 grow w-64'), {
		direction: 'column', align: 'center', justify: 'between', gap: 8, padding: 16, grow: true, width: 256
	});
	assert.equal(resolve('flex').direction, 'row');
	assert.equal(resolve('p-4 px-3').padding, '16 12 16 12');
	assert.equal(resolve('px-3 p-4').padding, '16 12 16 12'); // Tailwind's order, not the attribute's
	assert.equal(resolve('p-4', 'box', false, 13).padding, 13);
});

test('text utilities', () => {
	assert.deepEqual(resolve('text-2xl font-bold text-center', 'text'), { size: 24, weight: 'bold', textAlign: 'center' });
	assert.match(resolve('text-surface-600-400', 'text').color, /^light-dark\(#[\da-f]{6}, #[\da-f]{6}\)$/);
	const h4 = resolve('h4', 'text');
	assert.equal(h4.size, 20);
	assert.equal(h4.weight, 'bold');
});

test('btn: size variables come from another class, whatever the order', () => {
	const base = resolve('btn preset-filled-primary-500', 'button');
	assert.deepEqual([base.size, base.padding, base.radius], [16, '7 11 7 11', 8]);
	const small = resolve('btn-sm btn', 'button');
	assert.deepEqual([small.size, small.padding], [14, '6 10 6 10']);
	assert.equal(resolve('btn px-8', 'button').padding, '7 32 7 32');
	assert.match(base.background, /^#[\da-f]{6}$/);
	assert.match(base.color, /^#[\da-f]{6}$/);
	// Skeleton's hover: lighter in light mode, darker in dark mode.
	assert.match(base.hoverBackground, /^light-dark\(/);
	assert.equal(base.direction, undefined);
});

test('disabled buttons fade and do not hover', () => {
	const style = resolve('btn preset-filled-primary-500', 'button', true);
	assert.equal(style.opacity, 0.5);
	assert.equal(style.hoverBackground, undefined);
	assert.equal(resolve('btn disabled:opacity-60', 'button', true).opacity, 0.6);
	assert.equal(resolve('btn disabled:opacity-60', 'button').opacity, undefined);
});

test('input: its ring is a border', () => {
	const style = resolve('input', 'input');
	assert.equal(style.borderWidth, 1);
	assert.match(style.borderColor, /^light-dark\(/);
	assert.match(style.placeholderColor, /^light-dark\(/);
	assert.equal(style.width, undefined);
});

test('card, borders, dark variants, opacity modifiers', () => {
	assert.equal(resolve('card').radius, 8);
	assert.equal(resolve('rounded-full').radius, 9999);
	const bordered = resolve('border border-surface-200-800');
	assert.equal(bordered.borderWidth, 1);
	assert.match(bordered.borderColor, /^light-dark\(/);
	assert.equal(resolve('bg-white dark:bg-black').background, 'light-dark(#ffffff, #000000)');
	assert.match(resolve('bg-primary-500/20').background, /^#[\da-f]{6}33$/);
	assert.match(resolve('preset-tonal').background, /^light-dark\(#[\da-f]{6}1a, #[\da-f]{6}1a\)$/);
});

test('values', () => {
	assert.equal(toHex(color('oklch(0.57 0.21 258.29)')), '#0770ef'); // what lightningcss gives
	assert.equal(toHex(color('color-mix(in oklab, #ff0000 50%, transparent)')), '#ff000080');
	assert.equal(toHex(color('color-mix(in srgb, #000 50%, #fff)')), '#808080');
	assert.equal(toHex(color('rgb(0 0 0 / 0.1)')), '#0000001a');
	assert.equal(color('rebeccapurple'), null);
	assert.deepEqual(measure('calc((1rem - calc(0.25rem * 0.5)) / 2 + 0.25rem)', 16), { value: 11, unit: 'px' });
	assert.deepEqual(measure('10px - 2px - 3px', 16), { value: 5, unit: 'px' });
	assert.equal(measure('1px * 1px', 16), null);
	assert.equal(measure('10vw', 16), null);
	assert.equal(substitute('var(--a, 2px)', () => 'var(--a)'), '2px'); // a cycle: the fallback
	assert.equal(substitute('var(--a)', () => null), null);
});

test('scan and warnings', async () => {
	const dir = mkdtempSync(join(root, '.test-'));
	try {
		mkdirSync(join(dir, 'src'));
		writeFileSync(join(dir, 'src/A.svelte'), `<script>let { on, mode } = $props(); // the theme's color\nconst look = 'preset-tonal', size = 'p-3 gap-1';</script>
			<box class="card md:p-8 nope {on ? 'p-4' : 'p-2'}"><box class={['gap-2', mode === 'row' && 'flex-row', { 'mt-4': on }]} class:grid={on} /></box>`);
		const { candidates, used } = scan([join(dir, 'src')]);
		assert.deepEqual([...used.keys()].sort(), ['card', 'flex-row', 'gap-2', 'grid', 'md:p-8', 'mt-4', 'nope', 'p-2', 'p-4']);
		for (const cls of ['preset-tonal', 'p-3', 'gap-1']) assert.ok(candidates.has(cls), cls);
		writeFileSync(join(dir, 'package.json'), '{}');
		const warnings = [];
		const code = await skeleton().load({ root: dir, warn: (m) => warnings.push(m), watch() {} });
		assert.match(code, /createEngine\(\{"rem":16/);
		assert.deepEqual(warnings.map((w) => /"([^"]+)"/.exec(w)[1]).sort(), ['grid', 'md:p-8', 'mt-4', 'nope']);
	} finally {
		rmSync(dir, { recursive: true });
	}
});
