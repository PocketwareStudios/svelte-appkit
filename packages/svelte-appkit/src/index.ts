/// <reference path="./elements.d.ts" />
// svelte-appkit: Svelte 5 components rendered as native views. Build the app with the Vite plugin
// (`svelte-appkit/vite`), which turns it into one script for a native host (SvelteHost on macOS,
// iOS and Android), then mount the root component:
//
//   import { mount } from 'svelte-appkit';
//   import App from './App.svelte';
//   mount(App);
import './web'; // fetch, WebSocket, localStorage: before the app's own modules can use them
import { mount as svelteMount, type Component } from 'svelte';
import renderer, { root } from './renderer';

export { renderer, root };
export { flush, RNode } from './renderer';
export type { NativeEvent, Op } from './renderer';
export type { HostWeb } from './web';

/** Mounts `App` as the content of the host's window (or screen). */
export function mount<Props extends Record<string, any>>(App: Component<Props>, props?: Props) {
	return svelteMount(App, { target: root, renderer, props: props ?? ({} as Props) });
}
