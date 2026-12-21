// The Vite setup for a svelte-appkit app: Svelte compiled against the native renderer, and the app
// built as one self-contained script (IIFE) that a native host evaluates (no DOM, no modules).
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { svelte } from '@sveltejs/vite-plugin-svelte';

/** Every compiled component imports the renderer by this absolute path (relative ones aren't allowed). */
export const rendererPath = fileURLToPath(new URL('./src/renderer.ts', import.meta.url));

/** @param {import('./vite.d.ts').SvelteAppKitOptions} [options] */
export function svelteAppKit(options = {}) {
	const { entry = 'src/main.ts', outDir = 'dist', fileName = 'app.js', svelte: svelteOptions = {} } = options;
	return [
		svelte({
			...svelteOptions,
			compilerOptions: {
				...svelteOptions.compilerOptions,
				experimental: { ...svelteOptions.compilerOptions?.experimental, customRenderer: rendererPath }
			}
		}),
		{
			name: 'svelte-appkit',
			config(config) {
				return {
					// Svelte's client runtime, minus the DOM-only parts (see the svelte/renderer docs).
					resolve: { conditions: ['svelte-custom-renderer'] },
					build: {
						lib: {
							entry: resolve(config.root ?? process.cwd(), entry),
							formats: ['iife'],
							name: 'SvelteAppKitApp',
							fileName: () => fileName
						},
						target: 'es2022',
						// Images imported by the app are inlined as data: URLs, which is how <img> gets bundled assets.
						assetsInlineLimit: Number.MAX_SAFE_INTEGER,
						minify: false,
						outDir,
						emptyOutDir: true
					}
				};
			}
		}
	];
}

export default svelteAppKit;
