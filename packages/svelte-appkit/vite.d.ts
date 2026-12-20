import type { Plugin } from 'vite';
import type { Options } from '@sveltejs/vite-plugin-svelte';
import type { StylePlugin } from './src/style';

export interface SvelteAppKitOptions {
	/** The app's entry module, relative to Vite's root. Default `src/main.ts`. */
	entry?: string;
	/** Default `dist`. */
	outDir?: string;
	/** The script the host loads. Default `app.js`. */
	fileName?: string;
	/** What `class` means: a styling engine, e.g. `skeleton()` from `svelte-appkit/skeleton`. Default: ignored. */
	style?: StylePlugin;
	/** Passed on to @sveltejs/vite-plugin-svelte (the custom renderer is set for you). */
	svelte?: Partial<Options>;
}

export const rendererPath: string;
export function svelteAppKit(options?: SvelteAppKitOptions): Plugin[];
export default svelteAppKit;
