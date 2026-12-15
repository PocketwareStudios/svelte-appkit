import { defineConfig } from 'vite';
import { svelteAppKit } from 'svelte-appkit/vite';

// Builds dist/app.js: one script that the hosts (run.sh, ios/, android/) load.
export default defineConfig({
	plugins: [svelteAppKit()]
});
