import { defineConfig } from 'vite';
import { svelteAppKit } from 'svelte-appkit/vite';
import { skeleton } from 'svelte-appkit/skeleton';

// Builds dist-styled/app.js: the demo of `class` with the Skeleton engine (./run.sh --styled).
export default defineConfig({
	plugins: [
		svelteAppKit({
			entry: 'src/styled/main.ts',
			outDir: 'dist-styled',
			style: skeleton({ theme: 'cerberus', content: ['src/styled'] })
		})
	]
});
