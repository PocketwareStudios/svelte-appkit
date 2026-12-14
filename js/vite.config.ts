import { resolve } from 'node:path';
import { defineConfig } from 'vite';
import { svelte } from '@sveltejs/vite-plugin-svelte';

// Every component renders through src/renderer.ts (an absolute path: relative ones are not
// allowed, since every compiled component imports it).
const renderer = resolve(import.meta.dirname, 'src/renderer.ts');

export default defineConfig({
	plugins: [
		svelte({
			compilerOptions: { experimental: { customRenderer: renderer } }
		})
	],
	resolve: {
		// Svelte's client runtime, minus the DOM-only parts (see the svelte/renderer docs).
		conditions: ['svelte-custom-renderer']
	},
	build: {
		// One self-contained script, evaluated by JavaScriptCore in the Swift host (no DOM, no modules).
		lib: {
			entry: resolve(import.meta.dirname, 'src/main.ts'),
			formats: ['iife'],
			name: 'SvelteAppKit',
			fileName: () => 'app.js'
		},
		target: 'es2022',
		minify: false,
		outDir: 'dist',
		emptyOutDir: true
	}
});
