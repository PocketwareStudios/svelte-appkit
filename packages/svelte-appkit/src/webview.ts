// Talking to a <webview name="...">: the page sends strings to the app with
// `window.appkit.postMessage(string)` (the element's `onmessage`, `e.currentTarget.data`), and the app
// sends to the page with `postToWebView`, which the page receives as a `message` event on `window`.
//
//   <webview name="score" html={page} onmessage={(e) => handle(JSON.parse(e.currentTarget.data))} />
//
//   import { postToWebView } from 'svelte-appkit/webview';
//   postToWebView('score', JSON.stringify({ play: true }));     // page: addEventListener('message', (e) => e.data)
//
// Messages are strings: send JSON for anything structured.

import { findByName, sendCommand } from './renderer';

/** Delivers `data` to the page as a `message` event. False if no such webview is on screen yet. */
export function postToWebView(name: string, data: string): boolean {
	const node = findByName(name);
	return !!node && sendCommand(node, { type: 'post', data: String(data) });
}

/** Runs `js` in the page (the result is dropped: have the page `appkit.postMessage` an answer). */
export function evaluateInWebView(name: string, js: string): boolean {
	const node = findByName(name);
	return !!node && sendCommand(node, { type: 'eval', js });
}
